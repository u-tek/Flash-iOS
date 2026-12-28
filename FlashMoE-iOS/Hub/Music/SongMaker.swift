/*
 * SongMaker.swift — makes a song on the phone with ACE Music (ComfyEngine's MusicMaker) and keeps
 * it: Hub/songs/<id>.m4a with one songs.json index. The sound comes in parts of about half a
 * minute, written to the file as they're done, so a song that's stopped keeps what there is.
 * They're also handed over as they come (`live`), so SongPlayer can play a song that isn't done.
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
import UIKit

/// What the phone is making, besides a reply.
@MainActor enum PhoneWork {
    /// A picture or a song: what the user asks for waits for that too.
    static var isTaken: Bool { LocalDiffusion.shared.isBusy || SongMaker.shared.isBusy }
    /// That, or an answer that's written again to see what made it: what can wait, waits. For
    /// what the user asks for, those runs give way.
    static var isMaking: Bool { isTaken || TrialDesk.shared.isOnPhone }
}

@MainActor @Observable
final class SongShelf {
    static let shared = SongShelf()
    private(set) var songs: [Song] = []
    /// The one the Songs page is about to be opened for.
    @ObservationIgnored var opens: UUID?

    static var dir: URL { HubPaths.dir("songs") }
    private var index: URL { Self.dir.appendingPathComponent("songs.json") }

    private init() {
        if let d = try? Data(contentsOf: index), let all = try? JSONDecoder().decode([Song].self, from: d) { songs = all }
    }

    func url(_ s: Song) -> URL { Self.dir.appendingPathComponent(s.file) }

    /// The same file under the song's title, for sharing it.
    func named(_ s: Song) -> URL {
        let fm = FileManager.default, folder = Self.sharing(s.id), to = folder.appendingPathComponent(Songs.fileName(s.title) + ".m4a")
        if fm.fileExists(atPath: to.path) { return to }
        do {
            try? fm.removeItem(at: folder)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.linkItem(at: url(s), to: to)
            return to
        } catch { return url(s) }
    }
    private static func sharing(_ id: UUID) -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("shared-\(id.uuidString)") }

    fileprivate func add(_ s: Song, from made: URL) throws {
        try FileManager.default.moveItem(at: made, to: url(s))
        songs.insert(s, at: 0)
        save()
    }

    func song(_ id: UUID) -> Song? { songs.first { $0.id == id } }

    func rename(_ id: UUID, _ title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let i = songs.firstIndex(where: { $0.id == id }) else { return }
        songs[i].title = t
        save()
        SongPlayer.shared.changed(id)
    }

    func delete(_ id: UUID) {
        guard let s = song(id) else { return }
        SongPlayer.shared.drop(id)
        try? FileManager.default.removeItem(at: url(s))
        try? FileManager.default.removeItem(at: Self.sharing(id))
        songs.removeAll { $0.id == id }
        save()
    }

    private func save() {
        guard !UIDemo.isOn else { return }
        try? JSONEncoder().encode(songs).write(to: index, options: .atomic)
    }

    /// Screenshot mode: songs without their sound.
    func demo(_ all: [Song]) { songs = all }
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
    /// the one on its way, by the number it will have on the shelf
    private(set) var id: UUID?
    private(set) var title = ""
    private(set) var style = ""
    /// what was asked for, and how much of it can be heard
    private(set) var seconds = 0.0
    private(set) var done = 0.0
    private(set) var bars: [Float] = []
    /// its sound, as far as it has come
    private(set) var live: SongPCM?
    /// why the last one didn't work
    var problem: String?
    /// The model is downloaded.
    private(set) var hasModel = SongModel.isHere
    /// It's only being unpacked, for no song in particular.
    private(set) var isPreparing = false
    var isBusy: Bool { phase != nil }
    /// A song can be asked for.
    var isReady: Bool { hasModel && !isPreparing }

    /// "Composing 40%", "0:21 of 3:00 made"
    var status: String {
        switch phase {
        case nil: ""
        case .unpacking(let done): "Unpacking \(Songs.percent(done))"
        case .loading: "Loading"
        case .making(let stage, let part): Songs.status(stage, part, made: done, of: seconds)
        }
    }

    private let stop = AtomicFlag()
    /// The engine is at work, and has the phone's memory.
    private var running = false
    /// Set while a song has the other models freed, which asks songs to give way too.
    @TaskLocal static var makesRoom = false

    func cancel() { stop.set(true) }

    /// Another model is wanted: the song ends here, with what there is of it.
    func giveWay() async {
        guard isBusy, !Self.makesRoom else { return }
        if !running {
            // Work done ahead doesn't count: the song is what's stopping that right now.
            if WorkAhead.isAhead || Tonight.isNight { return }
            // Nothing is loaded yet, and now nothing will be. Not waited for without end: what
            // it's freeing may be waiting here itself.
            stop.set(true)
            for _ in 0..<50 where isBusy && !running { try? await Task.sleep(for: .milliseconds(60)) }
            return
        }
        stop.set(true)
        while running { try? await Task.sleep(for: .milliseconds(60)) }
    }

    /// After a download, or once the model is deleted.
    func refresh() {
        let here = UIDemo.isOn ? hasModel : SongModel.isHere
        if here != hasModel { hasModel = here }
    }

    /// Straight after the download, when the phone has nothing else to do; or else the first
    /// song begins with it.
    func prepare() {
        refresh()
        guard hasModel, !UIDemo.isOn, !SongModel.isPacked, !PhoneWork.isMaking, !HubServices.shared.runner.isRunning, !Tonight.shared.isRunning,
              !WorkAhead.shared.isBusy, ModelActivity.shared.phase == nil, UIApplication.shared.applicationState == .active else { return }
        isPreparing = true
        problem = nil
        stop.set(false)
        phase = .unpacking(0)
        BackgroundWork.shared.begin("song", title: "Unpacking \(SongModel.name)")
        Task {
            var worked = false
            do {
                await makeRoom()
                if stop.get() || HubServices.shared.runner.isRunning { throw CancellationError() }
                running = true
                try await unpack()
                worked = true
            } catch {
                if !(error is CancellationError) {
                    problem = error.localizedDescription
                    DiagnosticsCenter.shared.recordError("song", error.localizedDescription)
                }
            }
            running = false; isPreparing = false; phase = nil
            BackgroundWork.shared.end("song", success: worked)
        }
    }

    @discardableResult
    func make(style: String, lyrics: String = "", seconds asked: Int, title: String? = nil, seed: UInt64? = nil, isPrivate: Bool = false) async throws -> Song {
        try Task.checkCancellation()
        if isPreparing {   // it goes on where that stopped
            stop.set(true)
            while isPreparing { try await Task.sleep(for: .milliseconds(60)) }
        }
        guard !isBusy else { throw DiffusionError("A song is already being made.") }
        guard !LocalDiffusion.shared.isBusy else { throw DiffusionError("A picture is being made.") }
        guard SongModel.isHere else { throw DiffusionError("The music model isn’t on this phone yet.") }
        let style = style.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !style.isEmpty else { throw DiffusionError("Describe the song first.") }
        let order = MusicMaker.Order(style: style, lyrics: lyrics, seconds: Double(min(Songs.longest, max(10, asked))), seed: seed ?? UInt64.random(in: 0..<1 << 32))
        let id = UUID(), named = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.id = id
        self.title = named.isEmpty ? Songs.title(for: style) : named
        self.style = style
        seconds = order.seconds; done = 0; bars = []
        problem = nil
        stop.set(false)
        phase = .loading
        BackgroundWork.shared.begin("song", title: "Making a song")
        DiagnosticsCenter.shared.doing("song", "\(Int(order.seconds)) s, \(MusicText.isInstrumental(lyrics) ? "instrumental" : "sung")")
        var worked = false
        defer {
            running = false; phase = nil
            self.id = nil; live = nil
            BackgroundWork.shared.end("song", success: worked)
            DiagnosticsCenter.shared.doing("song", nil)
        }
        do {
            await makeRoom()
            if stop.get() || Task.isCancelled { throw CancellationError() }
            running = true
            if !SongModel.isPacked { try await unpack() }
            let song = try await run(order, id, isPrivate)
            SongPlayer.shared.changed(id)
            worked = true
            return song
        } catch {
            SongPlayer.shared.drop(id)
            if !(error is CancellationError) { DiagnosticsCenter.shared.recordError("song", error.localizedDescription) }
            throw error
        }
    }

    private func makeRoom() async {
        await Self.$makesRoom.withValue(true) { await OnDeviceRuntimes.unloadAll() }
        let engine = HubServices.shared.engine
        if engine.state == .ready || engine.modelInfo != nil { engine.unloadModel() }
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
        if !isPreparing { phase = .loading }
    }

    private func run(_ order: MusicMaker.Order, _ id: UUID, _ isPrivate: Bool) async throws -> Song {
        let folder = SongModel.folder, stop = stop, title = title
        let pcm = try? SongPCM(rate: MusicText.sampleRate)   // (without it the song is only heard once it's done)
        live = pcm
        defer { pcm?.finish() }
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
                    do { try pcm?.add(sound) } catch { pcm?.finish() }
                    let bars = tape.bars, seconds = tape.seconds
                    Self.tell { $0.bars = bars; $0.done = seconds }
                })
                bpm = made.bpm; key = made.key
            } catch is CancellationError where tape.seconds >= 10 {
                // stopped, with enough of it to keep
            }
            tape.close()
            return Song(id: id, date: Date(), title: title, style: order.style, lyrics: order.lyrics, seconds: tape.seconds, bpm: bpm, key: key, seed: order.seed, bars: tape.bars,
                        isPrivate: isPrivate ? true : nil)
        }.value
        try SongShelf.shared.add(song, from: file)
        if !stop.get() { RoutineWatch.shared.ready(.song, id: song.id.uuidString, "The song “\(song.title)” is ready.", plain: "A song is ready.") }
        return song
    }

    /// Screenshot mode: a song that's being made, or no model yet.
    func demo(model: Bool, id: UUID? = nil, title: String = "", seconds: Double = 0, done: Double = 0, bars: [Float] = []) {
        hasModel = model
        self.id = id; self.title = title; self.seconds = seconds; self.done = done; self.bars = bars
        phase = id == nil ? nil : .making(.sound, seconds > 0 ? done / seconds : 0)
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
