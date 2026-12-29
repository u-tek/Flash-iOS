/*
 * SongPlayer.swift — plays songs, one at a time for the whole app: from their file, or while
 * they're being made, as far as they've come (SongPCM). It goes on with the phone locked, where
 * the lock screen shows the title and the controls, and makes way for whatever else needs the
 * phone's sound: a voice, dictation, a recording, a call.
 *
 * A lid can lie on it (`lid`): the phone closing over it, or a finger. That's a filter in its way
 * to the speaker, not only less of it.
 *
 * The sound is handed to an audio engine a second at a time, some seconds ahead, so the page (and
 * the pause when the app is left) can keep the main thread busy without a gap.
 */

import AVFoundation
import MediaPlayer
import Observation
import HubKit

@MainActor @Observable
final class SongPlayer {
    static let shared = SongPlayer()

    /// The song that's in: playing, paused, or played to its end.
    private(set) var current: UUID?
    private(set) var isPlaying = false
    /// seconds
    private(set) var at = 0.0
    /// Where a finger holds it; it isn't heard until it's let go.
    private(set) var held: Double?
    /// How muffled it is: 0 not at all, 1 as if the phone were shut over it.
    private(set) var lid = 0.0

    /// Where its sound comes from.
    private enum Source {
        case file(AVAudioFile)
        /// still being made, or just done
        case live(SongPCM)

        var format: AVAudioFormat? {
            switch self {
            case .file(let f): f.processingFormat
            case .live(let p): AVAudioFormat(standardFormatWithSampleRate: Double(p.rate), channels: 2)
            }
        }
        var rate: Double { switch self { case .file(let f): f.processingFormat.sampleRate; case .live(let p): Double(p.rate) } }
        /// how much of it there is
        var frames: Int { switch self { case .file(let f): Int(f.length); case .live(let p): p.frames } }
        var isWhole: Bool { switch self { case .file: true; case .live(let p): p.isDone } }

        func read(_ from: Int, _ count: Int) -> AVAudioPCMBuffer? {
            let n = min(count, frames - from)
            guard n > 0, let format, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)) else { return nil }
            switch self {
            case .file(let f):
                f.framePosition = AVAudioFramePosition(from)
                guard (try? f.read(into: b, frameCount: AVAudioFrameCount(n))) != nil, b.frameLength > 0 else { return nil }
            case .live(let p):
                let (left, right) = p.read(from: from, count: n)
                guard !left.isEmpty, let to = b.floatChannelData else { return nil }
                for i in left.indices { to[0][i] = left[i]; to[1][i] = right[i] }
                b.frameLength = AVAudioFrameCount(left.count)
            }
            return b
        }
    }

    @ObservationIgnored private var source: Source?
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var node: AVAudioPlayerNode?
    @ObservationIgnored private var filter: AVAudioUnitEQ?
    /// what a finger set, and whether the phone's hinge decides instead
    @ObservationIgnored private var lidByHand = 0.0
    @ObservationIgnored private var hinge = HingeHold()
    /// what's heard of the lid by now, and what brings it there
    @ObservationIgnored private var lidHeard = 0.0
    @ObservationIgnored private var lidMoves: Task<Void, Never>?
    /// the frame the node began at, and the next one it gets
    @ObservationIgnored private var base = 0
    @ObservationIgnored private var next = 0
    /// It has played all there is of a song that's being made.
    @ObservationIgnored private var isWaiting = false
    @ObservationIgnored private var waited = 0
    @ObservationIgnored private var loop: Task<Void, Never>?
    /// a call or an alarm stopped it
    @ObservationIgnored private var interrupted = false
    @ObservationIgnored private var restarts: [Date] = []
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var hasCommands = false

    private static let ahead = 9.0

    private init() {}

    // MARK: what the pages use

    /// How long it is, once it's done.
    func long(_ id: UUID) -> Double {
        let maker = SongMaker.shared
        return maker.id == id ? maker.seconds : SongShelf.shared.song(id)?.seconds ?? 0
    }

    /// As far as it can be played.
    func made(_ id: UUID) -> Double { SongMaker.shared.id == id ? SongMaker.shared.done : long(id) }

    func plays(_ id: UUID) -> Bool { current == id && isPlaying }
    func time(_ id: UUID) -> Double { current == id ? held ?? at : 0 }

    func toggle(_ id: UUID) { if plays(id) { pause() } else { play(id) } }

    func play(_ id: UUID) {
        guard !RecordingNow.isOn else { return }   // it would cut the recording off
        if Dictation.shared.phase == .listening {   // what was said stays in the box
            Task { await Dictation.shared.finish(); play(id) }
            return
        }
        guard load(id, toPlay: true), let source else { return }
        held = nil
        // from the start again
        if source.isWhole, at >= Double(source.frames) / source.rate - 0.3 { at = 0 }
        if isPlaying { return }
        Speech.shared.stop()
        LearnHosts.now?.makeWay()
        LearnTape.now?.pause()
        if VoiceStage.shared.isOn { VoiceStage.shared.end() }
        RecordingDesk.hush()
        interrupted = false
        restarts = []
        do { try start() } catch { failed(error) }
        tellPhone()
    }

    func pause() {
        interrupted = false
        guard isPlaying else { return }
        halt()
        tellPhone()
    }

    /// A finger on the wave: shows where it would go on.
    func hold(_ id: UUID, at time: Double) {
        guard load(id) else { return }
        held = max(0, min(made(id), time))
    }

    /// And there it goes on, if it was playing.
    func letGo() {
        guard let to = held else { return }
        held = nil
        go(to: to)
    }

    func seek(_ id: UUID, to time: Double) {
        guard load(id) else { return }
        go(to: max(0, min(made(id), time)))
    }

    /// Muffled this far by a finger. That stays until the phone is moved, or another song is played:
    /// in a chat there's nothing that would show it.
    func muffle(_ closed: Double) {
        hinge.touched()
        lidByHand = closed
        cover(closed)
    }

    /// The phone is folded over it. Flat again, or shut and put away, it's as it was.
    func folds(_ h: Hinge) {
        hinge.moves(h)
        cover(hinge.leads ? HingeLid.closed(at: h.degrees, from: hinge.start ?? 180) : lidByHand)
    }

    /// It's heard a moment later, without a crackle.
    private func cover(_ closed: Double) {
        let to = min(1, max(0, closed))
        guard to != lid else { return }
        lid = to
        guard lidMoves == nil else { return }   // it's on its way, and goes there instead
        lidMoves = Task { [weak self] in
            while let self, !Task.isCancelled, self.lidHeard != self.lid {
                self.lidHeard = HingeLid.eased(self.lidHeard, to: self.lid, after: 0.02)
                self.setFilter()
                try? await Task.sleep(for: .milliseconds(20))
            }
            self?.lidMoves = nil
        }
    }

    private func setFilter() {
        guard let filter, let band = filter.bands.first, let rate = source?.rate else { return }
        filter.bypass = lidHeard == 0
        band.frequency = Float(min(HingeLid.cutoff(lidHeard), rate * 0.45))
        filter.globalGain = Float(HingeLid.quieter(lidHeard))
    }

    /// Something else wants the phone's sound: silence now, and nothing on the lock screen. The
    /// audio session isn't touched, it's about to be the other's.
    nonisolated static func makeWay() {
        if Thread.isMainThread { MainActor.assumeIsolated { shared.leave() } }
        else { DispatchQueue.main.async { MainActor.assumeIsolated { shared.leave() } } }
    }

    private func leave() {
        LearnHosts.now?.makeWay()   // a lesson makes way for the same things
        LearnTape.now?.pause()
        interrupted = false
        guard current != nil else { return }
        if isPlaying { halt() }
        clearPhone()
    }

    /// The song is gone.
    func drop(_ id: UUID) {
        guard current == id else { return }
        let was = isPlaying
        halt()
        if was { rest() }
        source = nil; current = nil; at = 0; held = nil; interrupted = false
        clearPhone()
    }

    /// Its title or its length isn't what it was.
    func changed(_ id: UUID) { if current == id, hasCommands { tellPhone() } }

    /// Screenshot mode: in the middle of a song.
    func demo(_ id: UUID, at time: Double, playing: Bool) { current = id; at = time; isPlaying = playing }

    // MARK: playing

    private func load(_ id: UUID, toPlay: Bool = false) -> Bool {
        if UIDemo.isOn { return false }
        if current == id, let source, isPlaying || !isShort(source, id) { return true }
        let from: Source, before = current == id ? at : 0
        if SongMaker.shared.id == id {
            guard let live = SongMaker.shared.live, live.frames > 0 else { return false }
            from = .live(live)
        } else {
            guard let s = SongShelf.shared.song(id), let f = try? AVAudioFile(forReading: SongShelf.shared.url(s)), f.length > 0 else { return false }
            from = .file(f)
        }
        let was = isPlaying
        halt()
        if current != id {
            lidByHand = 0
            if !hinge.leads { cover(0) }
        }
        source = from; current = id; at = before; held = nil; interrupted = false
        if was, !toPlay { rest(); tellPhone() }
        return true
    }

    /// There's more in the song's file than what came in while it was made (the phone was full).
    private func isShort(_ s: Source, _ id: UUID) -> Bool {
        guard case .live(let p) = s, p.isDone, SongMaker.shared.id != id, let song = SongShelf.shared.song(id) else { return false }
        return Double(p.frames) / Double(p.rate) < song.seconds - 0.5
    }

    private func start() throws {
        guard let source, let format = source.format else { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
        let engine = AVAudioEngine(), node = AVAudioPlayerNode(), filter = AVAudioUnitEQ(numberOfBands: 1)
        filter.bands[0].filterType = .lowPass
        filter.bands[0].bypass = false
        engine.attach(node)
        engine.attach(filter)
        engine.connect(node, to: filter, format: format)
        engine.connect(filter, to: engine.mainMixerNode, format: format)
        self.filter = filter
        lidHeard = lid
        setFilter()
        engine.prepare()
        try engine.start()
        self.engine = engine; self.node = node
        base = min(source.frames, max(0, Int(at * source.rate))); next = base
        isWaiting = false; waited = 0
        isPlaying = true
        watch(engine)
        fill()
        node.play()
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, let self, self.isPlaying else { return }
                self.tick()
            }
        }
    }

    /// Stops the sound where it is.
    private func halt() {
        loop?.cancel(); loop = nil
        if isPlaying, let source { at = Double(now) / source.rate }
        isPlaying = false
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        node?.stop()
        engine?.stop()
        node = nil; engine = nil; filter = nil
    }

    /// The others can go on with theirs.
    private func rest() { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }

    /// The frame that's being heard. An engine that iOS has stopped (a call, headphones) can't tell
    /// any more: then it's where the last look found it.
    private var now: Int {
        guard !isWaiting, let source else { return next }
        guard let node, let t = node.lastRenderTime, let p = node.playerTime(forNodeTime: t), p.sampleRate > 0 else {
            return min(next, max(base, Int(at * source.rate)))
        }
        return min(next, base + max(0, Int(Double(p.sampleTime) / p.sampleRate * source.rate)))
    }

    private func fill() {
        guard let source, let node else { return }
        let here = now
        while Double(next - here) < Self.ahead * source.rate, let b = source.read(next, Int(source.rate)) {
            node.scheduleBuffer(b, completionHandler: nil)
            next += Int(b.frameLength)
        }
    }

    private func tick() {
        guard let source, let node else { return }
        if isWaiting {
            if source.frames > next + Int(source.rate) || (source.isWhole && source.frames > next) {
                // the next part is there: the node counts from here
                base = next
                isWaiting = false; waited = 0
                fill()
                guard next > base else { end(); return }
                node.play()
                tellPhone()
            } else if source.isWhole {
                end()
            } else {
                waited += 1
                if waited > 1200 { halt(); rest(); tellPhone() }   // three minutes: with the app left, the song may be waiting for it
            }
            return
        }
        fill()
        let here = now
        at = Double(here) / source.rate
        guard here >= next else { return }
        if source.isWhole, next >= source.frames { end(); return }
        node.stop()
        isWaiting = true
        tellPhone()
    }

    private func end() {
        guard let source else { return }
        halt()
        at = Double(source.frames) / source.rate
        rest()
        tellPhone()
    }

    private func go(to time: Double) {
        let was = isPlaying
        halt()
        at = time
        if was { do { try start() } catch { failed(error) } }
        tellPhone()
    }

    private func failed(_ error: Error) {
        halt()
        DiagnosticsCenter.shared.recordError("song", "playing: \(error.localizedDescription)")
        AskStage.shared.say("The sound isn't available right now")
    }

    // MARK: calls, headphones

    private func watch(_ engine: AVAudioEngine) {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        let center = NotificationCenter.default
        observers = [
            // headphones in or out: the engine has to begin again
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                // a moment later: headphones that were taken out pause it first, or it would go on out loud
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(200))
                    self?.again()
                }
            },
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
                let gone = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
                if gone { Task { @MainActor in self?.pause() } }
            },
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
                let began = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
                if began { Task { @MainActor in self?.hush() } }
            },
        ]
    }

    private func again() {
        guard isPlaying, let engine, !engine.isRunning else { return }
        restarts = restarts.filter { $0.timeIntervalSinceNow > -10 } + [Date()]
        guard restarts.count < 6 else { pause(); return }
        go(to: Double(now) / (source?.rate ?? 1))
    }

    /// A call or an alarm: quiet until it's over.
    private func hush() {
        guard isPlaying else { return }
        halt()
        tellPhone()
        interrupted = true
        observers = [NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let over = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.ended.rawValue
            let goOn = AVAudioSession.InterruptionOptions(rawValue: n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0).contains(.shouldResume)
            if over { Task { @MainActor in self?.unhush(goOn) } }
        }]
    }

    private func unhush(_ goOn: Bool) {
        let mine = interrupted
        interrupted = false
        if mine, goOn, let id = current { play(id) }
    }

    // MARK: the lock screen

    private func tellPhone() {
        guard let id = current, !UIDemo.isOn else { return }
        setUpCommands()
        let title = SongShelf.shared.song(id)?.title ?? SongMaker.shared.title
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyPlaybackDuration: long(id),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: at,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying && !isWaiting ? 1.0 : 0.0,
        ]
    }

    private func clearPhone() {
        guard hasCommands else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        let c = MPRemoteCommandCenter.shared()
        for command in [c.playCommand, c.pauseCommand, c.togglePlayPauseCommand, c.changePlaybackPositionCommand] as [MPRemoteCommand] {
            command.isEnabled = false
            command.removeTarget(nil)
        }
        hasCommands = false
    }

    private func setUpCommands() {
        guard !hasCommands else { return }
        hasCommands = true
        let c = MPRemoteCommandCenter.shared()
        _ = c.playCommand.addTarget(handler: Self.does { p, _ in if let id = p.current { p.play(id) } })
        _ = c.pauseCommand.addTarget(handler: Self.does { p, _ in p.pause() })
        _ = c.togglePlayPauseCommand.addTarget(handler: Self.does { p, _ in if let id = p.current { p.toggle(id) } })
        _ = c.changePlaybackPositionCommand.addTarget(handler: Self.does { p, t in if let id = p.current, let t { p.seek(id, to: t) } })
        for command in [c.playCommand, c.pauseCommand, c.togglePlayPauseCommand, c.changePlaybackPositionCommand] as [MPRemoteCommand] { command.isEnabled = true }
    }

    /// Built outside the main actor: the phone may call it on a thread of its own.
    private nonisolated static func does(_ what: @escaping @MainActor (SongPlayer, Double?) -> Void) -> (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        { event in
            let time = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime
            DispatchQueue.main.async { MainActor.assumeIsolated { what(shared, time) } }
            return .success
        }
    }
}
