/*
 * MoodDesk.swift — what the mood sliders of a chat stand on: which models have them, and the
 * directions and end stops of each one.
 *
 * They're for models llama.cpp runs on this phone (MoodVectors.engines); no other engine here
 * lets its layers be added to. The first time a model's sliders are opened, it reads a few dozen
 * answers in every mood and writes short replies with more and more of each, until they fall
 * apart (HubKit's MoodLessons, MoodVectors, MoodMeasure, FallingApart). That takes some
 * minutes, gives way to anything that's asked, and goes on from where it was. What comes of it is
 * kept in a small file per model.
 *
 * Never in a companion's chat: who they are and what they won't do is theirs (`allows`).
 * The slider from Reserved to Flirty is in the same panel and works by what a model is told
 * (DarkDesk), so chats with other models have the panel for that one alone.
 */

import Foundation
import Observation
import HubKit
import LocalEngines

@MainActor
@Observable
final class MoodDesk {
    static let shared = MoodDesk()

    /// The chat whose sliders are out, and how much of the page they cover.
    private(set) var open: UUID?
    var height: CGFloat = 0
    /// The model that's being found out about (MoodFiles' name for it), and how far along it is.
    private(set) var finding: Finding?
    struct Finding: Equatable { var name: String; var part: Double }
    /// Why it couldn't be done.
    private(set) var failed: Failed?
    struct Failed: Equatable { var name: String; var text: String }
    /// goes up when a model's moods are known
    private var version = 0

    @ObservationIgnored private var work: Task<Void, Never>?
    /// What's known already of the model that's in the works.
    @ObservationIgnored private var partial: Partial?
    private struct Partial {
        let name: String
        var making: MoodMaking
        var vectors: MoodVectors?
        /// what it writes left alone
        var usual: [MoodReply] = []
        var measure = MoodMeasure()
        var seconds = 0.0
    }

    // MARK: Who has them

    /// Chats with companions keep their rules, and chats that change a widget or a profile answer in code.
    static func allows(_ c: Conversation) -> Bool { c.companionId == nil && c.widgetId == nil && c.profileId == nil }

    /// The model whose mood this chat's sliders move. Nil: there are none.
    static func model(_ c: Conversation?) -> LocalModel? {
        guard let c, allows(c), let ref = Seal.model(of: c), ref.providerId == ProviderStore.onDeviceId,
              let m = HubServices.shared.providers.localModels.first(where: { $0.name == ref.model }), MoodFiles.canMove(m) else { return nil }
        return m
    }

    /// This chat has sliders: a model's moods, the one from Reserved to Flirty, or both.
    func has(_ c: Conversation?) -> Bool { Self.model(c) != nil || DarkDesk.shared.offers(c) }

    func isKnown(_ m: LocalModel) -> Bool { version >= 0 && MoodFiles.vectors(m) != nil }

    /// What goes with a question in this chat; the engine leaves it out when the model has no moods.
    static func levels(_ c: Conversation) -> MoodLevels? {
        guard allows(c), let l = c.mood, !l.isResting else { return nil }
        return l
    }

    // MARK: Out and away

    func isOut(_ c: Conversation?) -> Bool { c != nil && open == c?.id && has(c) }

    func show(_ chat: UUID) {
        failed = nil
        open = chat
        // out already, after it couldn't be done: once more
        if let m = Self.model(HubServices.shared.store.conversation(chat)) { find(m) }
    }

    func hide() { open = nil }

    // MARK: Finding a model's moods

    /// Starts on it, once: nothing happens when they're known.
    func find(_ m: LocalModel) {
        let name = MoodFiles.name(m)
        guard !isKnown(m), finding?.name != name, failed?.name != name else { return }
        work?.cancel()
        finding = Finding(name: name, part: partial?.name == name ? part : 0)
        work = Task {
            while !Task.isCancelled, finding?.name == name { await turn(m, name) }
        }
    }

    private var part: Double {
        guard let p = partial else { return 0 }
        guard p.vectors != nil else { return 0.4 * Double(p.making.taught) / Double(MoodLessons.all.count) }
        return 0.4 + 0.6 * p.measure.progress
    }

    /// One go at it, when the phone's models have nothing else to do. Anything that's asked
    /// ends it (WorkAhead), and the next go carries on.
    private func turn(_ m: LocalModel, _ name: String) async {
        guard !HubServices.shared.runner.isRunning, !PhoneWork.isMaking, TalkMaker.shared.making == nil, ModelActivity.shared.phase == nil else {
            try? await Task.sleep(for: .seconds(1))
            return
        }
        await WorkAhead.shared.giveWay()
        guard !Task.isCancelled else { return }
        guard !WorkAhead.shared.isBusy else {
            try? await Task.sleep(for: .seconds(1))
            return
        }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            WorkAhead.shared.start {
                let began = Date()
                do { try await self.learn(m, name) } catch {
                    if !(error is CancellationError), !Task.isCancelled, self.finding?.name == name {
                        self.failed = Failed(name: name, text: error.localizedDescription)
                        self.finding = nil
                        DiagnosticsCenter.shared.log("mood: \(name) couldn't be found out: \(error.localizedDescription)")
                    }
                }
                if self.partial?.name == name { self.partial?.seconds += Date().timeIntervalSince(began) }
                await LlamaRunner.shared.endMoods()
                done.resume()
            }
        }
        // whoever it gave way to comes first
        if finding != nil { try? await Task.sleep(for: .seconds(1)) }
    }

    private static let cannot = LocalEngineError("This model’s mood can’t be changed.")

    private func learn(_ m: LocalModel, _ name: String) async throws {
        try await LocalModelProvider(model: m, engine: HubServices.shared.engine).open()
        let llama = LlamaRunner.shared
        guard let inside = await llama.inside, MoodVectors.engines.contains(inside.architecture),
              let layers = MoodVectors.middle(of: inside.layers) else { throw Self.cannot }
        var p = partial ?? Partial(name: name, making: MoodMaking(width: inside.width, layers: layers))
        if p.name != name { p = Partial(name: name, making: MoodMaking(width: inside.width, layers: layers)) }
        func keep() throws {
            guard finding?.name == name else { throw CancellationError() }   // another model's turn
            partial = p
            finding = Finding(name: name, part: part)
            try Task.checkCancellation()
        }
        try keep()

        // the same questions answered in every mood: what differs is the mood
        while p.making.taught < MoodLessons.all.count {
            let lesson = MoodLessons.all[p.making.taught]
            var next = p.making
            for axis in MoodAxis.allCases {
                let low = try await llama.moodRows(lesson.answer(axis, high: false), to: lesson.asked, layers: layers)
                let high = try await llama.moodRows(lesson.answer(axis, high: true), to: lesson.asked, layers: layers)
                next.add(axis, low: low, high: high)
            }
            next.finishedQuestion()
            p.making = next
            try keep()
        }
        guard var v = p.vectors ?? p.making.vectors() else { throw Self.cannot }
        p.vectors = v

        // more and more of each, until what it writes falls apart
        if p.usual.isEmpty {
            p.usual = try await Self.replies(MoodMeasure.usual, v, next: [])
            guard FallingApart.canCompare(p.usual) else { throw Self.cannot }
        }
        while let trial = p.measure.next {
            let sign = FallingApart.sign(in: try await Self.replies(trial, v, next: p.usual), usual: p.usual)
            p.measure.result(fellApart: sign != nil)
            try keep()
        }
        guard !p.measure.isHopeless else { partial = nil; throw Self.cannot }
        v.measured(p.measure.ends)
        guard MoodFiles.save(v, m) else { throw LocalEngineError("There’s no room to keep what was found.") }
        let stops = MoodAxis.allCases.map { a in v.ends[a].map { String(format: "%@ -%.2f +%.2f", a.rawValue, $0.low, $0.high) } ?? "" }
        DiagnosticsCenter.shared.log("mood: \(name) found, layers \(layers.lowerBound) to \(layers.upperBound) of \(inside.layers), \(p.measure.tried) trials, stops \(stops.joined(separator: ", ")), \(Int(p.seconds)) s before the last go")
        partial = nil
        finding = nil
        version += 1
    }

    /// `next`: the usual replies. The first reply that falls apart is enough.
    private static func replies(_ t: MoodMeasure.Trial, _ v: MoodVectors, next usual: [MoodReply]) async throws -> [MoodReply] {
        let mood = t.strengths.isEmpty ? nil : LocalSteering(id: "trial", width: v.width, layers: v.layers, rows: v.sum(t.strengths))
        var out: [MoodReply] = []
        for q in t.questions {
            let r = try await LlamaRunner.shared.moodReply(to: q, steering: mood, maxTokens: t.tokens)
            let one = MoodReply(question: q, text: r.text, each: r.likelihoods)
            out.append(one)
            if !usual.isEmpty, FallingApart.sign(of: one, usual: usual) != nil { break }
        }
        return out
    }
}

/// The models' moods on disk. From any thread.
enum MoodFiles {
    private static let lock = NSLock()
    /// The one used last, and nil in it when that model has none yet.
    nonisolated(unsafe) private static var last: (name: String, vectors: MoodVectors?)?

    static func canMove(_ m: LocalModel) -> Bool {
        guard m.engine == .gguf, let a = ModelFacts.of(m).architecture else { return false }
        return MoodVectors.engines.contains(a)
    }

    /// The model's folder, its file and its size: another download is another model.
    static func name(_ m: LocalModel) -> String {
        "\(m.key)-\(m.mainFile ?? "")-\(m.sizeBytes)".replacingOccurrences(of: "/", with: "-")
    }

    private static func file(_ name: String) -> URL { HubPaths.dir("moods").appendingPathComponent(name + ".mood") }

    static func vectors(_ m: LocalModel) -> MoodVectors? {
        guard canMove(m) else { return nil }
        let name = Self.name(m)
        lock.lock(); defer { lock.unlock() }
        if let last, last.name == name { return last.vectors }
        let v = (try? Data(contentsOf: file(name))).flatMap { MoodFile.read($0) }
        last = (name, v)
        return v
    }

    @MainActor static func save(_ v: MoodVectors, _ m: LocalModel) -> Bool {
        let name = Self.name(m)
        guard let d = MoodFile.data(v), (try? d.write(to: file(name), options: .atomic)) != nil else { return false }
        lock.lock(); last = (name, v); lock.unlock()
        // the files of models that aren't here any more
        let here = Set(HubServices.shared.providers.localModels.map { MoodFiles.name($0) + ".mood" } + [name + ".mood"])
        for f in (try? FileManager.default.contentsOfDirectory(at: HubPaths.dir("moods"), includingPropertiesForKeys: nil)) ?? []
        where !here.contains(f.lastPathComponent) { try? FileManager.default.removeItem(at: f) }
        return true
    }

    /// What the engine adds for these sliders. Nil while they rest, and for a model whose moods aren't known.
    static func steering(_ levels: MoodLevels?, _ m: LocalModel) -> LocalSteering? {
        guard let levels, !levels.isResting, let v = vectors(m), let rows = v.sum(levels) else { return nil }
        let id = MoodAxis.allCases.map { a in String(format: "%.2f %.3f %.3f", levels[a], v.ends[a]?.low ?? 0, v.ends[a]?.high ?? 0) }
        return LocalSteering(id: id.joined(separator: ", "), width: v.width, layers: v.layers, rows: rows)
    }
}

extension LocalModelProvider {
    /// Loads the model the way a chat with it does, for work on the model itself.
    func open() async throws {
        guard model.engine == .gguf, let file = model.mainFile else { throw ProviderError("This GGUF download has no model file.") }
        await OnDeviceRuntimes.unloadAll(except: .gguf, engine: engine)
        try Task.checkCancellation()
        await ModelActivity.shared.set(.loading, "Loading \(model.name)")
        defer { ModelActivity.post(nil) }
        let vision = model.visionFile.map { (model.path as NSString).appendingPathComponent($0) }
        let free = await LlamaRunner.shared.loadedPath == nil ? MemoryRoom.free : nil
        do {
            try await LlamaRunner.shared.load((model.path as NSString).appendingPathComponent(file), contextTokens: contextTokens,
                                              vision: vision, helper: SpeedHelpers.path(for: model), settings: LoopChoice.settings(model))
        } catch { throw free.flatMap { MemoryRoom.short(model, context: contextTokens, free: $0) } ?? error }
    }
}
