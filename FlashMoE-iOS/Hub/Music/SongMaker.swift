/*
 * SongMaker.swift — makes a song on the phone with ACE Music (ComfyEngine's MusicMaker) and keeps
 * it: Hub/songs/<id>.m4a with one songs.json index. The sound comes in parts of about half a
 * minute, written to the file as they're done, so a song that's stopped keeps what there is.
 *
 * The model needs the phone to itself. Other models are freed before it starts; when one of them
 * is wanted while a song is being made, the song ends there (`giveWay`). Work the app starts by
 * itself waits instead (`PhoneWork.isMaking`).
 */

import Foundation
import AVFoundation
import Observation
import ComfyEngine
import HubKit

/// Whether the phone is making a picture or a song, or writing an answer again to see what
/// made it: what can wait, waits.
@MainActor enum PhoneWork {
    static var isMaking: Bool { LocalDiffusion.shared.isBusy || SongMaker.shared.isBusy || TrialDesk.shared.isOnPhone }
}

@MainActor @Observable
final class SongShelf {
    static let shared = SongShelf()
    private(set) var songs: [Song] = []

    static var dir: URL { HubPaths.dir("songs") }
    private var index: URL { Self.dir.appendingPathComponent("songs.json") }

    private init() {
        if let d = try? Data(contentsOf: index), let all = try? JSONDecoder().decode([Song].self, from: d) { songs = all }
    }

    func url(_ s: Song) -> URL { Self.dir.appendingPathComponent(s.file) }

    fileprivate func add(_ s: Song, from made: URL) throws {
        try FileManager.default.moveItem(at: made, to: url(s))
        songs.insert(s, at: 0)
        save()
    }

    func rename(_ id: UUID, _ title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let i = songs.firstIndex(where: { $0.id == id }) else { return }
        songs[i].title = t
        save()
    }

    func delete(_ id: UUID) {
        guard let s = songs.first(where: { $0.id == id }) else { return }
        try? FileManager.default.removeItem(at: url(s))
        songs.removeAll { $0.id == id }
        save()
    }

    private func save() { try? JSONEncoder().encode(songs).write(to: index, options: .atomic) }
}

@MainActor @Observable
final class SongMaker {
    static let shared = SongMaker()

    enum Phase: Equatable {
        /// once, after the download
        case unpacking(Double)
        case loading
        case making(Songs.Stage, Double)
    }

    private(set) var phase: Phase?
    private(set) var title = ""
    /// what was asked for, and how much of it can be heard
    private(set) var seconds = 0.0
    private(set) var done = 0.0
    private(set) var bars: [Float] = []
    var isBusy: Bool { phase != nil }

    private let stop = AtomicFlag()
    /// The engine is at work, and has the phone's memory.
    private var running = false

    func cancel() { stop.set(true) }

    /// Another model is wanted: the song ends here, with what there is of it.
    func giveWay() async {
        guard running else { return }
        stop.set(true)
        while running { try? await Task.sleep(for: .milliseconds(60)) }
    }

    @discardableResult
    func make(style: String, lyrics: String = "", seconds asked: Int, title: String? = nil, seed: UInt64? = nil) async throws -> Song {
        guard !isBusy else { throw DiffusionError("A song is already being made.") }
        guard !LocalDiffusion.shared.isBusy else { throw DiffusionError("A picture is being made.") }
        guard SongModel.isHere else { throw DiffusionError("The music model isn’t on this phone yet.") }
        let style = style.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !style.isEmpty else { throw DiffusionError("Describe the song first.") }
        let order = MusicMaker.Order(style: style, lyrics: lyrics, seconds: Double(min(Songs.longest, max(10, asked))), seed: seed ?? UInt64.random(in: 0..<1 << 32))
        self.title = title ?? Songs.title(for: style)
        seconds = order.seconds; done = 0; bars = []
        stop.set(false)
        phase = .loading
        BackgroundWork.shared.begin("song", title: "Making a song")
        DiagnosticsCenter.shared.doing("song", "\(Int(order.seconds)) s, \(MusicText.isInstrumental(lyrics) ? "instrumental" : "sung")")
        var worked = false
        defer {
            running = false; phase = nil
            BackgroundWork.shared.end("song", success: worked)
            DiagnosticsCenter.shared.doing("song", nil)
        }
        do {
            // before `running`: this frees every other model, and asks songs to give way too
            await OnDeviceRuntimes.unloadAll()
            let engine = HubServices.shared.engine
            if engine.state == .ready || engine.modelInfo != nil { engine.unloadModel() }
            if stop.get() { throw CancellationError() }
            running = true
            if !SongModel.isPacked { try await unpack() }
            let song = try await run(order)
            worked = true
            return song
        } catch {
            if !(error is CancellationError) { DiagnosticsCenter.shared.recordError("song", error.localizedDescription) }
            throw error
        }
    }

    private func unpack() async throws {
        phase = .unpacking(0)
        let folder = SongModel.folder, stop = stop
        try await Task.detached(priority: .userInitiated) {
            try MusicFiles.pack(folder) { done in
                if stop.get() { throw CancellationError() }
                EngineHooks.pausePoint()
                Self.tell { $0.phase = .unpacking(done) }
            }
        }.value
        phase = .loading
    }

    private func run(_ order: MusicMaker.Order) async throws -> Song {
        let folder = SongModel.folder, stop = stop, title = title
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("song-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: file) }   // (moved by then, when it worked)
        let song = try await Task.detached(priority: .userInitiated) { () -> Song in
            let tape = try SongTape(file, seconds: order.seconds)
            var bpm: String?, key: String?
            do {
                let made = try await MusicMaker.make(order, from: folder, progress: { stage, part in
                    if stop.get() { throw CancellationError() }
                    let s: Songs.Stage = switch stage { case .planning: .planning; case .composing: .composing; case .sound: .sound }
                    BackgroundWork.shared.progress(Songs.whole(s, part))
                    Self.tell { $0.phase = .making(s, part) }
                }, part: { sound in
                    try tape.add(sound)
                    let bars = tape.bars, seconds = tape.seconds
                    Self.tell { $0.bars = bars; $0.done = seconds }
                })
                bpm = made.bpm; key = made.key
            } catch is CancellationError where tape.seconds >= 10 {
                // stopped, with enough of it to keep
            }
            tape.close()
            return Song(date: Date(), title: title, style: order.style, lyrics: order.lyrics, seconds: tape.seconds, bpm: bpm, key: key, seed: order.seed, bars: tape.bars)
        }.value
        try SongShelf.shared.add(song, from: file)
        if !stop.get() { RoutineWatch.shared.ready(.song, id: song.id.uuidString, "The song “\(song.title)” is ready.", plain: "A song is ready.") }
        return song
    }

    /// From the engine's thread, in order; nothing once the song is over.
    nonisolated private static func tell(_ change: @escaping @MainActor (SongMaker) -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { if shared.running { change(shared) } } }
    }
}

/// The song's file while it's being made. Used from the engine's thread only.
private final class SongTape: @unchecked Sendable {
    private var file: AVAudioFile?
    private let format: AVAudioFormat
    private var loud: SongBars
    private var frames = 0

    var bars: [Float] { loud.bars }
    var seconds: Double { Double(frames) / Double(MusicText.sampleRate) }

    init(_ url: URL, seconds: Double) throws {
        let f = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Double(MusicText.sampleRate),
                                                            AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000])
        file = f; format = f.processingFormat
        loud = SongBars(seconds: seconds, rate: MusicText.sampleRate)
    }

    /// left, right, left, …
    func add(_ sound: [Float]) throws {
        let n = sound.count / 2
        guard n > 0, let file else { return }
        guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)), let to = b.floatChannelData, format.channelCount == 2, !format.isInterleaved else {
            throw DiffusionError("The song couldn't be written.")
        }
        b.frameLength = AVAudioFrameCount(n)
        for i in 0..<n {
            to[0][i] = min(1, max(-1, sound[2 * i]))
            to[1][i] = min(1, max(-1, sound[2 * i + 1]))
        }
        try file.write(from: b)
        loud.take(sound)
        frames += n
    }

    /// The file can be read once it's let go.
    func close() { file = nil }
}
