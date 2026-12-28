/*
 * TalkMaker.swift — two voices talk a report, a file or a recording through. A model writes the
 * conversation part by part (TwoVoices in HubKit) and each turn is spoken as soon as its line is
 * there, by a voice on this phone, so you can listen while the rest is still being written. It's
 * kept with the recordings, its words with it.
 *
 * The model is the one the text's own page asks. What's private stays with one on the phone or
 * the PC, and so does the talk about it (AppPage.staysHere).
 */

import AVFoundation
import Foundation
import HubKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class TalkMaker {
    static let shared = TalkMaker()

    /// What's talked through.
    struct Source {
        var title: String
        /// Only for a model on the phone or the PC.
        var isPrivate: Bool
        /// The model it was made with; nil: the one for new chats.
        var model: ModelRef?
        var pages: @Sendable () async -> [String]
    }

    /// The talk that's being made, and what it's at.
    private(set) var making: UUID?
    var doing: String { needsVoices ? "Getting the voices ready" : step }
    private var step = ""
    private var needsVoices = false
    @ObservationIgnored private var work: Task<Void, Never>?
    /// The ones that can go on: this one, and those something went wrong with.
    @ObservationIgnored private var jobs: [UUID: Job] = [:]

    private var store: RecordingStore { .shared }
    private var hub: HubServices { .shared }

    /// One talk from its text to its last turn.
    @MainActor private final class Job {
        let id: UUID, source: Source, model: ModelRef
        var parts: [String] = [], next = 0
        var script = TwoVoices.Script()
        /// The last things that were written.
        var said: [TwoVoices.Turn] = []
        var cast: Cast?
        /// What its voices can't say it with English ones; settled by the first turns.
        var language: String?
        var turns = 0, silent = 0
        /// Its sound can't be made any more.
        var broken: Error?

        init(id: UUID, source: Source, model: ModelRef) { self.id = id; self.source = source; self.model = model }
    }

    /// Who talks. Without natural ones the iPhone's own do.
    @MainActor private struct Cast {
        var natural: [NaturalVoice.Config] = []
        var phone: [(voice: AVSpeechSynthesisVoice?, pitch: Float)] = []
        /// Its own, so reading aloud doesn't cut it off.
        let synth = SystemVoice()
    }

    // MARK: starting one

    func start(file: FileRef, room: Bool) {
        let url = file.url, isPDF = UTType(filenameExtension: url.pathExtension)?.conforms(to: .pdf) == true
        start(Source(title: (file.name as NSString).deletingPathExtension, isPrivate: isOverPrivate) {
            await Task.detached(priority: .userInitiated) { FileDesk.words(url, isPDF: isPDF) }.value
        }, room: room)
    }

    func start(report run: ResearchRun, room: Bool) {
        let job = run.job
        start(Source(title: job.question, isPrivate: isOverPrivate || JournalMind.isPrivate(run.model) || AppPage.chat(run.chat).staysHere, model: run.model) {
            TwoVoices.pages(Report(job), asked: job.question)
        }, room: room)
    }

    func start(recording r: Recording, room: Bool) {
        let lines = r.lines
        start(Source(title: r.title, isPrivate: isOverPrivate || AppPage.recording(r.id).staysHere) { [RecordingReading.words(lines)] }, room: room)
    }

    /// It was opened from a page that's only for a model here.
    private var isOverPrivate: Bool { hub.router.path.contains { $0.staysHere } }

    private func start(_ source: Source, room: Bool) {
        guard making == nil else { AskStage.shared.say("One talk at a time"); return }
        let id = UUID()
        making = id
        step = "Reading"
        work = Task {
            guard let ref = await model(for: source) else {
                making = nil
                AskStage.shared.say(source.isPrivate ? "That needs a model on this phone" : "Pick a model first")
                return
            }
            guard !Task.isCancelled else { making = nil; return }
            Speech.shared.stop()
            RecordingDesk.hush()
            jobs = jobs.filter { store.recording($0.key) != nil }
            jobs[id] = Job(id: id, source: source, model: ref)
            store.add(talk: Recording(id: id, date: Date(), duration: 0, title: source.title, segments: [], speakers: RecordingReading.Speakers(),
                                      talk: Recording.Talk(isPrivate: source.isPrivate || Self.staysHere(ref), isOpen: true)))
            RecordingDesk.on(id).player.expect(plays: true)
            hub.router.openBeside(.recording(id), room: room)
            await make(id)
        }
    }

    /// It would be answered on this phone or the PC now.
    private static func staysHere(_ ref: ModelRef) -> Bool { JournalMind.isPrivate(PCLink.shared.now(ref) ?? ref) }

    private func model(for s: Source) async -> ModelRef? {
        let here = await JournalMind.shared.modelNow()
        if let m = s.model, !s.isPrivate || Self.staysHere(m), (try? ProviderFactory.make(m, providers: hub.providers, engine: hub.engine)) != nil { return m }
        guard let m = hub.providers.resolvedDefault() else { return s.isPrivate ? here : nil }
        return s.isPrivate && !Self.staysHere(m) ? here : m
    }

    // MARK: stopping it

    /// What was said so far is kept.
    func stop() { work?.cancel() }

    func canGoOn(_ id: UUID) -> Bool { jobs[id] != nil && making == nil }

    /// After something went wrong: from the part it was at.
    func goOn(_ id: UUID) {
        guard canGoOn(id), store.recording(id) != nil else { return }
        making = id
        step = "Writing"
        store.update(id) { $0.error = nil }
        RecordingDesk.open(id)?.player.expect(plays: false)
        work = Task { await make(id) }
    }

    /// The talk was deleted.
    func forget(_ id: UUID) {
        jobs[id] = nil
        if making == id { stop() }
    }

    // MARK: making it

    private func make(_ id: UUID) async {
        guard let job = jobs[id], let r = store.recording(id) else { making = nil; return }
        var problem: Error?
        BackgroundWork.shared.begin("talk.\(id)", title: "Two voices talk")
        defer { BackgroundWork.shared.end("talk.\(id)", success: problem == nil) }
        DiagnosticsCenter.shared.doing("talk", "part \(job.next + 1)")
        do {
            if job.parts.isEmpty { try await read(job) }
            let sound = try TalkSound(store.url(r))
            let (turns, out) = AsyncStream.makeStream(of: TwoVoices.Turn.self)
            async let spoken: Void = speak(turns, job, sound)
            do { try await write(job, to: out) } catch { problem = error }
            out.finish()
            step = "Speaking"
            await spoken   // what's written is still said
            await sound.close()
            if let b = job.broken { job.broken = nil; problem = b }
            if problem == nil, job.turns == 0 { throw ProviderError("The model wrote nothing that could be said.") }
        } catch { problem = error }

        let isStopped = Task.isCancelled
        DiagnosticsCenter.shared.doing("talk", nil)
        making = nil
        needsVoices = false
        guard let now = store.recording(id) else {   // it was deleted
            try? FileManager.default.removeItem(at: store.url(r))
            return
        }
        RecordingDesk.open(id)?.grew(store.url(now), to: now.duration, more: false)
        if isStopped || problem == nil {
            jobs[id] = nil
            if !isStopped { Feel.done() }
            if now.lines.isEmpty { leave(id); return }
            store.update(id) { $0.error = nil }
            await Task { await pack(id) }.value   // not cancelled with this one
            store.readChapters(id)
        } else if let problem {
            DiagnosticsCenter.shared.recordError("talk", problem.localizedDescription)
            store.update(id) { $0.error = problem.localizedDescription }
        }
    }

    /// The text, in parts its model can take.
    private func read(_ job: Job) async throws {
        step = "Reading"
        let m = try ProviderFactory.make(job.model, providers: hub.providers, engine: hub.engine)
        let size = m.provider is AppleIntelligenceProvider ? 4_000 : Self.staysHere(job.model) ? 6_000 : 12_000
        let pages = await job.source.pages()
        let (parts, covers) = await Task.detached(priority: .userInitiated) { TwoVoices.parts(pages, size: size) }.value
        try Task.checkCancellation()
        guard !parts.isEmpty else { throw ProviderError("There's no text in this.") }
        job.parts = parts
        if covers < 1 { store.update(job.id) { $0.talk?.covers = covers } }
    }

    // MARK: writing

    private func write(_ job: Job, to out: AsyncStream<TwoVoices.Turn>.Continuation) async throws {
        while job.next < job.parts.count {
            let isLocal = (PCLink.shared.now(job.model) ?? job.model).providerId == ProviderStore.onDeviceId
            if isLocal {
                // a chat, a picture and a song go first
                if isTaken { step = "Waiting for the model" }
                while isTaken { try await Task.sleep(for: .seconds(1)) }
                try await NightRules.untilReady(overnight: false) { w in
                    if let w { step = w == .tooHot ? "Letting the phone cool down" : "Waiting: battery low" }
                }
            }
            step = "Writing"
            let part = job.parts[job.next]
            BackgroundWork.shared.progress(Double(job.next) / Double(job.parts.count))
            job.script.next(turns: TwoVoices.turns(for: part))
            var isDone = false
            do { isDone = try await write(part, job, thinks: false, isLocal: isLocal, to: out) }
            catch let e as ProviderError where e.status == 400 {
                // some models refuse to have thinking switched off, or a temperature
                isDone = try await write(part, job, thinks: true, isLocal: isLocal, to: out)
            }
            try Task.checkCancellation()
            if job.broken != nil { return }
            if isDone { job.next += 1 }
        }
    }

    private var isTaken: Bool { hub.runner.isRunning || PhoneWork.isMaking }

    /// One part. False: a chat needed the model, and there's more of this part to say.
    private func write(_ part: String, _ job: Job, thinks: Bool, isLocal: Bool, to out: AsyncStream<TwoVoices.Turn>.Continuation) async throws -> Bool {
        // the PC can go while it's at it, and what stands in for it must be private too
        let ref = PCLink.shared.now(job.model) ?? job.model
        if job.source.isPrivate, !JournalMind.isPrivate(ref) { throw ProviderError("That needs a model on this phone.") }
        let m = try ProviderFactory.make(ref, providers: hub.providers, engine: hub.engine)
        let prompt = TwoVoices.prompt(part, title: job.source.title, number: job.next + 1, of: job.parts.count, said: job.said)
        let tokens = TwoVoices.tokens(for: part)
        var request = ChatRequest(model: ref.model, system: TwoVoices.system, messages: [.user(prompt)],
                                  maxTokens: thinks ? tokens * 2 + 3000 : tokens, temperature: thinks ? nil : 0.5, reasoning: thinks ? nil : .off)
        request.stopsCircles = true
        var text = ""
        for try await ev in m.provider.stream(request) {
            if isLocal, isTaken { hand(job.script.take(text), job, out); return false }
            text.collect(ev)
            guard case .text(let t) = ev, t.contains("\n") else { continue }
            hand(job.script.take(text), job, out)
            if job.script.isStuck || job.broken != nil { break }
        }
        try Task.checkCancellation()
        hand(job.script.take(text, final: true), job, out)
        return true
    }

    private func hand(_ turns: [TwoVoices.Turn], _ job: Job, _ out: AsyncStream<TwoVoices.Turn>.Continuation) {
        for t in turns { out.yield(t) }
        job.said = Array((job.said + turns).suffix(6))
    }

    // MARK: talking

    private func speak(_ turns: AsyncStream<TwoVoices.Turn>, _ job: Job, _ sound: TalkSound) async {
        for await t in turns {
            do {
                let was = job.language
                if job.turns < 3 { job.language = NaturalVoice.otherLanguage((job.said.map(\.text) + [t.text]).joined(separator: " ")) }
                if job.cast == nil || job.language != was { try await choose(job) }
                let samples = try await say(t, job)
                try Task.checkCancellation()
                guard !samples.isEmpty else {
                    job.silent += 1
                    if job.silent > 2 { throw ProviderError("The voices didn't work.") }
                    continue
                }
                job.silent = 0
                let at = try await sound.add(samples)
                guard let r = store.recording(job.id) else { return }
                job.turns += 1
                store.update(job.id) { r in
                    r.segments = (r.segments ?? []) + [Transcriber.Segment(start: at.start, text: t.text)]
                    r.speakers?.add(t.who)
                    r.duration = at.end
                }
                if let desk = RecordingDesk.open(job.id) {
                    // not into a call, or over someone reading aloud
                    if job.turns == 1, VoicePlayer.anySpeaking || ModelHearing.listening > 0 { desk.player.pause() }
                    desk.grew(store.url(r), to: at.end, more: true)
                }
            } catch {
                if !Task.isCancelled { job.broken = error }
                return
            }
        }
    }

    /// The voice that's picked in Settings and one that sounds different. Never one that's paid for by the minute.
    private func choose(_ job: Job) async throws {
        needsVoices = true
        defer { needsVoices = false }
        var cast = Cast(), names: [String] = []
        let saved = UserDefaults.standard, isKokoro = NaturalVoice.source == NaturalVoice.kokoroSource
        if job.language == nil {
            let all = isKokoro ? KokoroVoice.voices : PhononVoice.voices
            if let p = TwoVoices.pair(all.map(\.id), picked: saved.string(forKey: isKokoro ? NaturalVoice.kokoroVoiceKey : NaturalVoice.phononVoiceKey)) {
                var isThere = false
                if isKokoro {
                    do { try await KokoroVoice.shared.prepare(); isThere = true } catch { DiagnosticsCenter.shared.log("[talk] \(error.localizedDescription)") }
                } else if NaturalVoice.source == NaturalVoice.phononSource || PhononVoice.isOnPhone {
                    isThere = await VoicePack.shared.ready(asked: PhononVoice.isOnPhone)   // a download only on Wi-Fi
                }
                try Task.checkCancellation()
                if isThere {
                    cast.natural = isKokoro ? [.kokoro(p.0), .kokoro(p.1)] : [.phonon(p.0), .phonon(p.1)]
                    names = [p.0, p.1].map { id in TwoVoices.firstName(all.first { $0.id == id }?.name ?? "") }
                }
            }
        }
        cast.phone = SystemVoice.two(job.language)
        if names.isEmpty { names = cast.phone.map { TwoVoices.firstName($0.voice?.name ?? "") } }
        job.cast = cast
        store.update(job.id) { r in
            r.speakers = RecordingReading.Speakers(lines: r.speakers?.lines ?? [], names: names.count == 2 && names[0] != names[1] && !names.contains("") ? [0: names[0], 1: names[1]] : [:])
        }
    }

    /// One turn as sound, with its pause.
    private func say(_ t: TwoVoices.Turn, _ job: Job) async throws -> [Float] {
        guard let cast = job.cast else { return [] }
        func trimmer() -> PauseTrimmer { PauseTrimmer(sampleRate: NaturalVoice.sampleRate, pause: TwoVoices.pause(after: t.text)) }
        var trim = trimmer(), out: [Float] = []
        if job.language == nil, cast.natural.indices.contains(t.who) {
            do {
                for try await s in NaturalVoice.samples(t.text, cast.natural[t.who]) { out += trim.add(s) }
            } catch {
                try Task.checkCancellation()
                DiagnosticsCenter.shared.log("[talk] \(error.localizedDescription)")
                out = []
                trim = trimmer()
                job.cast?.natural = []   // the iPhone's voices finish it
            }
        }
        if out.isEmpty, cast.phone.indices.contains(t.who) {
            let who = cast.phone[t.who]
            for await s in cast.synth.samples(t.text, language: job.language, voice: who.voice, pitch: who.pitch) { out += trim.add(s) }
        }
        return out.isEmpty ? [] : out + trim.finish()
    }

    // MARK: keeping it

    /// The wav becomes an m4a, a tenth of its size.
    private func pack(_ id: UUID) async {
        guard let r = store.recording(id), r.talk?.isOpen == true, let export = AVAssetExportSession(asset: AVURLAsset(url: store.url(r)), presetName: AVAssetExportPresetAppleM4A) else { return }
        let wav = store.url(r), to = RecordingStore.dir.appendingPathComponent("\(id.uuidString).m4a")
        try? FileManager.default.removeItem(at: to)
        do { try await export.export(to: to, as: .m4a) }
        catch {
            DiagnosticsCenter.shared.log("[talk] stays a wav: \(error.localizedDescription)")
            return
        }
        guard store.recording(id) != nil else { try? FileManager.default.removeItem(at: to); return }
        store.update(id) { $0.talk?.isOpen = nil }
        RecordingDesk.open(id)?.grew(to, to: r.duration, more: false)
        try? FileManager.default.removeItem(at: wav)
    }

    /// Nothing was said: it goes, and so does its page.
    private func leave(_ id: UUID) {
        let page = AppPage.recording(id), router = hub.router
        withAnimation(Theme.Motion.page) {
            if router.path.last == page { router.path.removeLast() }
            let ask = AskStage.shared.model(for: router.path.last)
            if ask.beside == page { ask.beside = nil }
        }
        store.delete(id)
    }

    /// The ones the app was closed on: they can't go on, as their text isn't kept.
    func tidyUp() async {
        for r in store.items where r.talk?.isOpen == true && r.id != making && jobs[r.id] == nil {
            if r.lines.isEmpty { store.delete(r.id); continue }
            store.update(r.id) { $0.error = nil }
            await pack(r.id)
        }
    }
}

/// A talk's sound while it's being made: a wav that gets longer with each turn.
private actor TalkSound {
    private static let rate = Int(NaturalVoice.sampleRate)
    private let file: FileHandle
    private var samples: Int

    init(_ url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) { try GrowingSound.header(samples: 0, rate: Self.rate).write(to: url) }
        let f = try FileHandle(forUpdating: url), end = try f.seekToEnd()
        file = f
        samples = max(0, (Int(end) - 44) / 2)
    }

    /// Where it starts and ends, in seconds.
    func add(_ sound: [Float]) throws -> (start: Double, end: Double) {
        let start = samples
        try file.seek(toOffset: UInt64(44 + samples * 2))
        try file.write(contentsOf: GrowingSound.bytes(sound))
        samples += sound.count
        try file.seek(toOffset: 0)
        try file.write(contentsOf: GrowingSound.header(samples: samples, rate: Self.rate))
        return (Double(start) / Double(Self.rate), Double(samples) / Double(Self.rate))
    }

    func close() { try? file.close() }
}
