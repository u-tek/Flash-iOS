/*
 * Transcriber.swift — speech to text on the phone, any length: with dictation's model once
 * it's on the phone, else with iOS 26's SpeechAnalyzer (long-form, fast, downloads its
 * language model once), else with the older recognizer.
 */

import Foundation
import AVFoundation
import CoreMedia
import HubKit
import Speech

enum Transcriber {
    struct Segment: Codable, Hashable {
        /// Seconds from the start of the audio.
        var start: Double
        var text: String
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Plain text, segments joined.
    static func text(_ segments: [Segment]) -> String {
        segments.map { $0.text.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// "[12:05] …" lines, for reading and for models.
    static func timestamped(_ segments: [Segment]) -> String {
        segments.compactMap { s in
            let t = s.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : "[\(clock(s.start))] \(t)"
        }.joined(separator: "\n")
    }

    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// Transcribes an audio or video file. `progress` gets the text so far.
    static func transcribe(_ url: URL, progress: (@MainActor (String) -> Void)? = nil) async throws -> [Segment] {
        if let read = await DictationPack.transcribe(url, progress: progress) { return read }
        if SpeechTranscriber.isAvailable {
            do { return try await analyze(url, progress: progress) }
            catch { NSLog("[transcribe] SpeechAnalyzer failed, falling back: \(error)") }
        }
        return try await legacy(url)
    }

    private static func analyze(_ url: URL, progress: (@MainActor (String) -> Void)?) async throws -> [Segment] {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) else {
            throw Failure(message: "Transcription doesn't support your iPhone's language yet.")
        }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                                            attributeOptions: [.audioTimeRange])
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await install.downloadAndInstall()
        }
        let file = try AVAudioFile(forReading: url)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let collect = Task { () throws -> [Segment] in
            var out: [Segment] = []
            for try await result in transcriber.results {
                let start = result.range.start.seconds
                out.append(Segment(start: start.isFinite ? start : (out.last?.start ?? 0),
                                   text: String(result.text.characters)))
                if let progress {
                    let soFar = text(out)
                    await progress(soFar)
                }
            }
            return out
        }
        do {
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            collect.cancel()
            throw error
        }
        return try await collect.value
    }

    /// Older recognizer: one segment, on device when the phone supports it.
    private static func legacy(_ url: URL) async throws -> [Segment] {
        let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        guard ok else { throw Failure(message: "Speech recognition is off for this app. Turn it on in Settings → Privacy → Speech Recognition.") }
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            throw Failure(message: "Speech recognition isn't available right now.")
        }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        else {
            // Apple's servers listen to it
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0, name = url.lastPathComponent
            try SentLog.shared.leaves(.voice, to: "", name: "Apple") { [SentPart(.you, "[\(name), \(SentWords.size(size))]")] }
        }
        request.addsPunctuation = true
        let text: String = try await withCheckedThrowingContinuation { c in
            var done = false
            recognizer.recognitionTask(with: request) { result, error in
                guard !done else { return }
                if let r = result, r.isFinal { done = true; c.resume(returning: r.bestTranscription.formattedString) }
                else if let error {
                    done = true
                    if let partial = result?.bestTranscription.formattedString, !partial.isEmpty { c.resume(returning: partial) }
                    else { c.resume(throwing: error) }
                }
            }
        }
        return [Segment(start: 0, text: text)]
    }
}
