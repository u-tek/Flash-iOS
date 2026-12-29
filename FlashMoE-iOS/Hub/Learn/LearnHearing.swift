/*
 * LearnHearing.swift — the ear of the Learn page. LearnMic records one word and draws how high the voice goes while it's
 * said. MandarinEar is Alibaba's Paraformer (FunASR) for the phone, through FluidAudio: a download of its own that says
 * which characters were said and when, so the tones of a longer word are cut in the right places. Without it the tones are
 * still heard, only less surely.
 */

import AVFoundation
import CryptoKit
import FluidAudio
import Foundation
import HubKit
import Observation
import os

// MARK: - one word from the microphone

@MainActor @Observable
final class LearnMic {
    /// 16 kHz mono, and how high the voice went.
    struct Said: Sendable {
        var sound: [Float]
        var track: ToneTrack
    }
    private(set) var isOn = false
    /// The curve so far.
    private(set) var live: [ToneDot] = []

    /// One is listening: the recogniser stays in memory for it.
    private(set) static var isUsed = false

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var sound = SoundKeeper()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var watch: NSObjectProtocol?
    @ObservationIgnored private var done: ((Said?) -> Void)?
    /// The button was pressed again: what there is counts.
    @ObservationIgnored private var isEnough = false

    /// Begins, and calls `done` once it's quiet again, `stop` was pressed or six seconds are over. Nil: the microphone wasn't there.
    func start(_ ear: ToneListener?, voice: ToneVoice, done: @escaping (Said?) -> Void) {
        guard !isOn, !Self.isUsed, Dictation.shared.phase == .off else { return }
        isOn = true; Self.isUsed = true; isEnough = false; live = []; self.done = done
        LearnVoice.stop()
        loop = Task {
            guard await AVAudioApplication.requestRecordPermission() else {
                AskStage.shared.say("Allow the microphone in Settings")
                return end(nil)
            }
            guard !Task.isCancelled else { return }
            Speech.shared.stop()
            SongPlayer.makeWay()
            do {
                do { try open() } catch {
                    try await Task.sleep(for: .milliseconds(350))   // the phone can take a moment to hand it over
                    try open()
                }
            } catch {
                guard !Task.isCancelled else { return }
                DiagnosticsCenter.shared.recordError("learn microphone", error.localizedDescription)
                AskStage.shared.say("The microphone isn't available")
                return end(nil)
            }
            guard !Task.isCancelled else { return }
            Feel.send()
            let said = await listen(ear, voice)
            guard !Task.isCancelled else { return }
            Feel.tick()
            end(said)
        }
    }

    func stop() { isEnough = true }
    /// Nobody wants to know any more.
    func cancel() {
        guard isOn else { return }
        loop?.cancel()
        done = nil
        end(nil)
    }

    private func end(_ s: Said?) {
        close()
        isOn = false; Self.isUsed = false
        let d = done
        done = nil
        d?(s)
    }

    /// Reads along, away from the screen, till they've stopped talking.
    private func listen(_ ear: ToneListener?, _ voice: ToneVoice) async -> Said? {
        let keeper = sound
        let began = Date()
        var pitch = ToneEar(rate: SpeechModel.rate), read = 0, isDone = false
        while !isDone {
            try? await Task.sleep(for: .milliseconds(45))
            guard !Task.isCancelled else { return nil }
            let before = pitch, from = read
            let (now, count, curve, isOver) = await Task.detached(priority: .userInitiated) { () -> (ToneEar, Int, [ToneDot], Bool) in
                let all = keeper.all
                var p = before
                if all.count > from { p.hear(Array(all[from...])) }
                return (p, all.count, ear?.live(p.track, voice: voice) ?? [], LearnMic.isOver(all))
            }.value
            pitch = now; read = count; live = curve
            // by the clock too: headphones that are pulled out stop the microphone without a word
            isDone = isOver || isEnough || Double(read) / SpeechModel.rate > 6 || Date().timeIntervalSince(began) > 8
        }
        pitch.end()
        return Said(sound: keeper.all, track: pitch.track)
    }

    /// Something was said, and it has been quiet since.
    nonisolated private static func isOver(_ s: [Float]) -> Bool {
        let step = Int(SpeechModel.rate / 10)
        guard s.count >= step * 9 else { return false }
        let loud = stride(from: 0, to: s.count - step + 1, by: step).map { i in (s[i..<(i + step)].reduce(Float(0)) { $0 + $1 * $1 } / Float(step)).squareRoot() }
        guard let most = loud.max(), most > 0.008, let quiet = loud.min() else { return false }
        let line = max(quiet * 2.5, most * 0.1)
        return loud.filter { $0 > line * 1.5 }.count >= 2 && loud.suffix(8).allSatisfy { $0 < line }
    }

    // MARK: the microphone

    private func open() throws {
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.record, mode: .default, options: [.allowBluetoothHFP])
        try s.setActive(true)
        let e = AVAudioEngine(), f = e.inputNode.outputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else { throw ProviderError("The microphone isn't available.") }
        let keeper = SoundKeeper()
        sound = keeper
        e.inputNode.installTap(onBus: 0, bufferSize: 1024, format: f) { b, _ in if let m = SoundKeeper.mono(b) { keeper.add(m) } }
        engine = e
        e.prepare()
        try e.start()
        // a call or Siri: what was said so far counts
        watch = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor in self?.stop() }
        }
    }

    private func close() {
        if let watch { NotificationCenter.default.removeObserver(watch) }
        watch = nil
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

// MARK: - the Mandarin recogniser

actor MandarinEar {
    static let shared = MandarinEar()
    static let size = "222 MB"
    static let page = "https://huggingface.co/FluidInference/paraformer-large-zh-coreml"

    @MainActor static let pack = ModelPack("Mandarin", size: size,
                                           wanted: { isOnPhone },   // it never comes by itself
                                           busy: { LearnMic.isUsed },
                                           onPhone: { isOnPhone },
                                           load: { try await shared.load($0) },
                                           unload: { Task { await shared.unload() } })

    /// It's there, and has room beside the model that teaches.
    @MainActor static func warmUp() {
        guard pack.isOnPhone, pack.state != .ready, os_proc_available_memory() > 700 * 1_048_576 else { return }
        pack.warmUp()
    }

    // MARK: its files

    private struct File { let path: String, bytes: Int, sha256: String }
    private static let version = "9b4faaa06e476f38ab4a6e011a4467629df09059"
    /// Only the small ones: the full-size models in the same place aren't fetched.
    private static let files = [
        File(path: "ParaformerPreprocessor.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "5ab78c2dbf08223650a6ebbd3d501e34700b86ddf6e099a4c7a9fe947c1d3412"),
        File(path: "ParaformerPreprocessor.mlmodelc/coremldata.bin", bytes: 330, sha256: "998336618c499cb44a66c39dcee7b37eff07a67e351de07beaf5563c11c7122d"),
        File(path: "ParaformerPreprocessor.mlmodelc/model.mil", bytes: 15_008, sha256: "1b9b18be0a35b11165269b1ca071a30af736deb314d8bd82d9540c769137a70e"),
        File(path: "ParaformerPreprocessor.mlmodelc/weights/weight.bin", bytes: 3_037_504, sha256: "69c630a115da5e4db36ec41662f0b776c0ef33ec6776d86f8cdaaba022518396"),
        File(path: "ParaformerCifAlphas.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "eab07ffe1555c52bf453304c7440181d05cb813c507f7d2b9dc690f893daee7f"),
        File(path: "ParaformerCifAlphas.mlmodelc/coremldata.bin", bytes: 358, sha256: "1fdc3a31784fdd4ce76d8f6662cc1d5266a4bcb9f8ebff1f7364e4af9b9bfb1b"),
        File(path: "ParaformerCifAlphas.mlmodelc/model.mil", bytes: 5_291, sha256: "7d1b26300097a8e9d227528395ecceb789478f89fee98be5679c7c5f8714c673"),
        File(path: "ParaformerCifAlphas.mlmodelc/weights/weight.bin", bytes: 1_575_168, sha256: "ca67890e3fd418ca1f3a227001ba4f1300d5523b8a49470bf3791eaba836bbee"),
        File(path: "ParaformerDecoder_int8.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "544bf35b7e52b54f0a84b9ece9ad6b0416a07a4cc707f5dd67e1f6027b3e1697"),
        File(path: "ParaformerDecoder_int8.mlmodelc/coremldata.bin", bytes: 370, sha256: "744496100b6309842b94410d0ddd1dce65b3da773e308f86da010f86967161d8"),
        File(path: "ParaformerDecoder_int8.mlmodelc/model.mil", bytes: 309_868, sha256: "2c2dea30cc84c5669d4baf547eafa2f40274a22fdc1e6732a3cdb2b192389bab"),
        File(path: "ParaformerDecoder_int8.mlmodelc/weights/weight.bin", bytes: 57_440_104, sha256: "1794d31522563f29357c6fdb5eb61bdb0cfe1cb9c1734265ae0cc5b154f702f6"),
        File(path: "ParaformerEncoder_int8.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "2ccb1ebd14f683926c047f44c52097b17ab7264f0d3be7f624a8e321e3770f5d"),
        File(path: "ParaformerEncoder_int8.mlmodelc/coremldata.bin", bytes: 387, sha256: "09cc778f64866a7c25d454816c7da566d96fb7d0a9ea13d070276c9828150e0b"),
        File(path: "ParaformerEncoder_int8.mlmodelc/model.mil", bytes: 806_287, sha256: "219bc0334ca64d84b232f7320c900794149b612152b1594739a2e9e9cbccd9a3"),
        File(path: "ParaformerEncoder_int8.mlmodelc/weights/weight.bin", bytes: 158_884_352, sha256: "e5a808ac41b0beade91c443ad13ee7aa8be85f94318bddc0d515f2334e147bef"),
        File(path: "vocab.json", bytes: 60_058, sha256: "14fcd6164b074459896831d6845b1c45d8832dc50c754c8cf4375481125f8ea2"),
    ]
    private static var folder: URL { HubPaths.dir("mandarin") }
    /// By size: the checksum was compared when it came.
    private static var missing: [File] {
        files.filter { f in ((try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(f.path).path))?[.size] as? Int) != f.bytes }
    }
    static var isOnPhone: Bool { missing.isEmpty }

    @MainActor static func delete() {
        guard !LearnMic.isUsed else { return }
        try? FileManager.default.removeItem(at: folder)
        pack.gone()
    }

    // MARK: in memory

    private var manager: ParaformerManager?

    private func load(_ told: @escaping @Sendable (Double) -> Void) async throws {
        guard manager == nil else { return }
        let all = Self.missing, whole = Double(max(1, all.reduce(0) { $0 + $1.bytes }))
        var had = 0
        for f in all {
            let before = had
            try await Self.fetch(f) { told(min(1, Double(before + $0) / whole)) }
            had += f.bytes
        }
        if !all.isEmpty {
            var u = Self.folder, v = URLResourceValues()
            v.isExcludedFromBackup = true
            try? u.setResourceValues(v)
        }
        manager = ParaformerManager(models: try ParaformerModels.load(from: Self.folder, precision: .int8))
    }
    private func unload() { manager = nil }

    /// What was said, character by character, with its times. Empty: it isn't in memory, or heard nothing.
    func words(_ sound: [Float]) async -> [TimestampedSegment] {
        guard let manager else { return [] }
        return (try? await manager.transcribeWithTimestamps(audio: sound)) ?? []
    }

    private static func fetch(_ f: File, told: @escaping @Sendable (Int) -> Void) async throws {
        guard let u = URL(string: "\(page)/resolve/\(version)/\(f.path)") else { throw URLError(.badURL) }
        let to = folder.appendingPathComponent(f.path), part = to.appendingPathExtension("part")
        try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        let held = OSAllocatedUnfairLock<URLSessionDownloadTask?>(initialState: nil)
        let progress = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                if let n = held.withLock({ $0?.countOfBytesReceived }) { told(Int(n)) }
            }
        }
        defer { progress.cancel() }
        let request = try URLRequest(url: u).leaving(.page, to: "Hugging Face")
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                let t = URLSession.shared.downloadTask(with: request) { url, r, e in
                    guard let url, (r as? HTTPURLResponse)?.statusCode == 200 else { c.resume(throwing: e ?? URLError(.badServerResponse)); return }
                    do {
                        try? FileManager.default.removeItem(at: part)
                        try FileManager.default.moveItem(at: url, to: part)   // it's gone once this returns
                        c.resume()
                    } catch { c.resume(throwing: error) }
                }
                held.withLock { $0 = t }
                t.resume()
            }
        } onCancel: { held.withLock { $0 }?.cancel() }
        try Task.checkCancellation()
        guard try sum(part) == f.sha256 else { try? FileManager.default.removeItem(at: part); throw URLError(.cannotDecodeContentData) }
        try? FileManager.default.removeItem(at: to)
        try FileManager.default.moveItem(at: part, to: to)
    }

    private static func sum(_ f: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: f)
        defer { try? h.close() }
        var s = SHA256()
        while let d = try h.read(upToCount: 1 << 20), !d.isEmpty { s.update(data: d) }
        return s.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
