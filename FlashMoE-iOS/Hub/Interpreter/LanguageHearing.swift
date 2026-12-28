/*
 * LanguageHearing.swift — hears one language and writes it down while it's spoken, with iOS's
 * own recognizers (SpeechAnalyzer), which run on the phone and send nothing. And the languages
 * the interpreter can offer, with the recognizer's part of each that iOS downloads once.
 */

import AVFoundation
import Foundation
import HubKit
import Network
import Observation
import Speech
import Translation

@MainActor
final class LanguageHearing: Hearing {
    var onWords: ((_ text: String?, _ over: Bool, _ failed: Bool) -> Void)?
    private let locale: Locale
    private let dictation: Bool
    private nonisolated let sound = SoundFeed()
    private var pieces = HeardPieces()
    private var analyzer: SpeechAnalyzer?
    private var opening: Task<Bool, Never>?
    private var reading: Task<Void, Never>?
    private var isOver = false

    /// `dictation`: the simpler recognizer, for a language the other one hasn't.
    init(_ locale: Locale, dictation: Bool) {
        self.locale = locale
        self.dictation = dictation
    }

    static func speech(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    }

    static func simple(_ locale: Locale) -> DictationTranscriber {
        DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults], attributeOptions: [])
    }

    nonisolated func hear(_ b: AVAudioPCMBuffer) { sound.add(b) }

    var settled: String { pieces.settled }

    func start() {
        guard opening == nil else { return }
        opening = Task { await self.open() }
    }

    private func open() async -> Bool {
        if dictation {
            let t = Self.simple(locale)
            reading = Task { [weak self] in
                do {
                    for try await r in t.results { self?.got(String(r.text.characters), r.isFinal) }
                    self?.ended(nil)
                } catch { self?.ended(error) }
            }
            return await feed(t)
        }
        let t = Self.speech(locale)
        reading = Task { [weak self] in
            do {
                for try await r in t.results { self?.got(String(r.text.characters), r.isFinal) }
                self?.ended(nil)
            } catch { self?.ended(error) }
        }
        return await feed(t)
    }

    /// The sound that came in while this was being set up goes first.
    private func feed(_ module: any SpeechModule) async -> Bool {
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            ended(ProviderError("no sound format for \(locale.identifier)"))
            return false
        }
        guard !isOver else { return false }
        // the next turn is moments away: the recognizer stays in memory for it
        let a = SpeechAnalyzer(modules: [module], options: SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .lingering))
        let (stream, c) = AsyncStream.makeStream(of: AnalyzerInput.self)
        analyzer = a
        sound.open(format, c)
        do {
            try await a.start(inputSequence: stream)
            return true
        } catch {
            ended(error)
            return false
        }
    }

    private func got(_ text: String, _ final: Bool) {
        guard !isOver else { return }
        pieces.add(text, final: final)
        onWords?(pieces.text, false, false)
    }

    private func ended(_ error: Error?) {
        guard !isOver else { return }
        isOver = true
        sound.close()
        if let error { DiagnosticsCenter.shared.log("[interpreter] hearing \(locale.identifier): \(error.localizedDescription)") }
        onWords?(pieces.text, true, error != nil)
    }

    func finish() async -> String {
        onWords = nil
        sound.close()
        if !isOver, opening != nil {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                var done = false
                let end = { if !done { done = true; c.resume() } }
                Task { await self.readRest(); end() }
                Task { try? await Task.sleep(for: .seconds(3)); end() }
            }
        }
        let t = pieces.text
        cancel()
        return t
    }

    private func readRest() async {
        guard let up = await opening?.value, up, let a = analyzer else { return }
        try? await a.finalizeAndFinishThroughEndOfInput()
        analyzer = nil
        await reading?.value
    }

    func cancel() {
        onWords = nil
        isOver = true
        sound.close()
        reading?.cancel()
        reading = nil
        guard let a = analyzer else { return }
        analyzer = nil
        Task { await a.cancelAndFinishNow() }
    }

    func forget(_ n: Int) -> Bool { false }
}

/// Brings the microphone's sound into the recognizer's own format. `add` runs on the audio
/// thread; what comes before the recognizer is ready is kept for it.
private final class SoundFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var out: AsyncStream<AnalyzerInput>.Continuation?
    private var format: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var early: [AVAudioPCMBuffer] = []
    private var closed = false

    func open(_ format: AVAudioFormat, _ out: AsyncStream<AnalyzerInput>.Continuation) {
        lock.withLock {
            self.format = format
            self.out = out
            for b in early { give(b) }
            early = []
            if closed { out.finish() }
        }
    }

    func add(_ b: AVAudioPCMBuffer) {
        lock.withLock {
            guard !closed else { return }
            if out != nil { give(b) } else if early.count < 400, let c = Self.copy(b) { early.append(c) }
        }
    }

    func close() {
        lock.withLock {
            closed = true
            out?.finish()
        }
    }

    private func give(_ b: AVAudioPCMBuffer) {
        guard let format, let out, b.frameLength > 0 else { return }
        if converter?.inputFormat != b.format {
            converter = AVAudioConverter(from: b.format, to: format)
            converter?.primeMethod = .none
        }
        guard let converter, let o = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(b.frameLength) * format.sampleRate / b.format.sampleRate) + 64) else { return }
        var given = false
        converter.convert(to: o, error: nil) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : b
        }
        if o.frameLength > 0 { out.yield(AnalyzerInput(buffer: o)) }
    }

    /// The microphone uses its own buffers again.
    private static func copy(_ b: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let from = b.floatChannelData?[0], let c = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: b.frameLength), let to = c.floatChannelData?[0] else { return nil }
        to.update(from: from, count: Int(b.frameLength))
        c.frameLength = b.frameLength
        return c
    }
}

/// The languages there are, and how far each one's recognizer is.
@MainActor
@Observable
final class LanguagePacks {
    static let shared = LanguagePacks()

    enum State: Equatable { case unknown, ready, needed, loading(Double), failed }

    /// by the language's id
    private(set) var states: [String: State] = [:]
    @ObservationIgnored private var work: [String: Task<Void, Never>] = [:]
    /// the recognizers' own locales, by code ("pt-BR")
    @ObservationIgnored private var speech: [String: Locale] = [:]
    @ObservationIgnored private var simple: [String: Locale] = [:]

    func state(_ l: InterpreterLanguage) -> State { states[l.id] ?? .unknown }

    /// What the phone can hear and translate.
    func offered() async -> [InterpreterLanguage] {
        let translator = await LanguageAvailability().supportedLanguages.map(\.minimalIdentifier)
        if SpeechTranscriber.isAvailable { speech = Self.byCode(await SpeechTranscriber.supportedLocales) }
        simple = Self.byCode(await DictationTranscriber.supportedLocales)
        let voices = await Task.detached { AVSpeechSynthesisVoice.speechVoices().map(\.language) }.value
        return InterpreterLanguages.offered(translator: translator, speech: Array(speech.keys), dictation: Array(simple.keys), voices: voices, phone: Locale.preferredLanguages)
    }

    private static func byCode(_ locales: [Locale]) -> [String: Locale] {
        var out: [String: Locale] = [:]
        for l in locales { out[l.identifier(.bcp47)] = l }
        return out
    }

    func hearing(_ l: InterpreterLanguage) -> LanguageHearing? {
        guard let locale = l.dictation ? simple[l.hear] : speech[l.hear] else { return nil }
        return LanguageHearing(locale, dictation: l.dictation)
    }

    /// Checks that it's on the phone, and gets it: by itself on Wi-Fi, on any network when it was
    /// asked for. `beside`: the other one in use.
    func get(_ l: InterpreterLanguage, beside: InterpreterLanguage?, asked: Bool) {
        guard work[l.id] == nil, let locale = l.dictation ? simple[l.hear] : speech[l.hear] else { return }
        let module: any SpeechModule
        if l.dictation { module = LanguageHearing.simple(locale) } else { module = LanguageHearing.speech(locale) }
        let keeps = [l.hear, beside?.hear].compactMap { $0 }
        work[l.id] = Task {
            await fetch(l.id, module, keeps, asked)
            work[l.id] = nil
        }
    }

    private func fetch(_ id: String, _ module: any SpeechModule, _ keeps: [String], _ asked: Bool) async {
        var watch: Task<Void, Never>?, guardian: Task<Void, Never>?
        defer { watch?.cancel(); guardian?.cancel() }
        do {
            guard let request = try await Self.request(module, keeps) else { states[id] = .ready; return }
            if !asked {
                guard await ModelPack.onFreeNetwork() else { states[id] = .needed; return }
                guardian = Task {
                    for await p in NWPathMonitor() where p.status == .satisfied && (p.isExpensive || p.isConstrained) {
                        request.progress.cancel()
                        work[id]?.cancel()
                    }
                }
            }
            states[id] = .loading(0)
            watch = Task {
                while !Task.isCancelled {
                    if case .loading(let old)? = states[id], request.progress.fractionCompleted > old { states[id] = .loading(request.progress.fractionCompleted) }
                    try? await Task.sleep(for: .milliseconds(400))
                }
            }
            try await request.downloadAndInstall()
            states[id] = .ready
        } catch {
            // left Wi-Fi: the rest waits for a tap
            let left: State = Task.isCancelled ? .needed : .failed
            states[id] = left
            DiagnosticsCenter.shared.log("[interpreter] getting \(id): \(error.localizedDescription)")
        }
    }

    /// iOS keeps a handful of languages for an app at a time: when they're all taken, the ones
    /// that aren't in use make room. nil: it's on the phone.
    private static func request(_ module: any SpeechModule, _ keeps: [String]) async throws -> AssetInstallationRequest? {
        do { return try await AssetInventory.assetInstallationRequest(supporting: [module]) } catch {
            // iOS may name a language another way than it was asked for
            for l in await AssetInventory.reservedLocales where !keeps.contains(where: { LanguageNames.same($0, l.identifier(.bcp47)) }) { await AssetInventory.release(reservedLocale: l) }
            return try await AssetInventory.assetInstallationRequest(supporting: [module])
        }
    }
}
