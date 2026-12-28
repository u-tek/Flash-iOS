/*
 * SpeakerModel.swift — hears which voice talks when in a recording: pyannote's community-1 with
 * WeSpeaker's voice prints and BUT's clustering, made for the Neural Engine by Fluid Inference
 * (CC BY 4.0), through FluidAudio. It runs on the phone. What it tells the voices apart by is
 * thrown away with the answer: nobody is known again in another recording.
 */

import CoreML
import FluidAudio
import Foundation
import HubKit
import os

actor SpeakerModel {
    static let shared = SpeakerModel()
    static let size = "22 MB"
    static let page = URL(string: "https://huggingface.co/FluidInference/speaker-diarization-coreml")!

    private static let onPhoneKey = "hub.speakers.onPhone"

    /// All of it has been downloaded.
    static var isOnPhone: Bool {
        let file = OfflineDiarizerModels.defaultModelsDirectory().appendingPathComponent("speaker-diarization/plda-parameters.json")
        return UserDefaults.standard.bool(forKey: onPhoneKey) && FileManager.default.fileExists(atPath: file.path)
    }

    private var models: OfflineDiarizerModels?

    /// Downloads what's missing and loads it.
    func load(_ progress: @escaping @Sendable (Double) -> Void) async throws {
        if models != nil { return }
        let c = MLModelConfiguration()
        c.computeUnits = .cpuAndNeuralEngine
        let m = try await OfflineDiarizerModels.load(configuration: c, progressHandler: { p in
            if case .downloading = p.phase { progress(p.fractionCompleted * 2) }   // the other half is getting it ready
        })
        UserDefaults.standard.set(true, forKey: Self.onPhoneKey)
        SpeechModel.noBackup("FluidAudio")
        models = m
    }

    func heard(in file: URL) async throws -> [RecordingReading.Heard] {
        guard let models else { throw ProviderError("The speaker model isn't loaded") }
        var c = OfflineDiarizerConfig.default
        c.segmentation.batchSize = 8   // a quarter of the memory of its usual 32
        let m = OfflineDiarizerManager(config: c)
        m.initialize(models: models)
        do {
            let r = try await m.process(file)
            return r.segments.map { RecordingReading.Heard(voice: $0.speakerId, start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds)) }
        } catch OfflineDiarizationError.noSpeechDetected { return [] }
    }

    func unload() { models = nil }
}

/// Its download, as dictation's.
@MainActor
enum SpeakerPack {
    private static var isListening = false

    static let shared = ModelPack("Speakers", size: SpeakerModel.size,
                                  wanted: { true },
                                  busy: { isListening },
                                  onPhone: { SpeakerModel.isOnPhone },
                                  load: { try await SpeakerModel.shared.load($0) },
                                  unload: { Task { await SpeakerModel.shared.unload() } })

    /// Who is heard when. `asked`: it may download on any network; by itself only on Wi-Fi (nil: it isn't there).
    static func heard(in file: URL, length: Double, asked: Bool) async throws -> [RecordingReading.Heard]? {
        guard await shared.ready(asked: asked) else {
            if asked { throw ProviderError("The speaker model couldn't be downloaded") }
            return nil
        }
        defer { shared.letGo() }
        #if !targetEnvironment(simulator)
        let left = Int(os_proc_available_memory() / 1_048_576), needed = 300 + Int(200 * length / 3600)
        guard left > needed else {
            DiagnosticsCenter.shared.log("[speakers] no room: \(left) MB left, \(needed) needed")
            throw ProviderError("Not enough memory for that now")
        }
        #endif
        isListening = true
        defer { isListening = false }   // before the one above
        DiagnosticsCenter.shared.doing("voice", "telling speakers apart")
        defer { DiagnosticsCenter.shared.doing("voice", nil) }
        let began = Date()
        let out = try await SpeakerModel.shared.heard(in: file)
        DiagnosticsCenter.shared.log(String(format: "[speakers] %.0f s of sound in %.1f s", length, Date().timeIntervalSince(began)))
        return out
    }
}
