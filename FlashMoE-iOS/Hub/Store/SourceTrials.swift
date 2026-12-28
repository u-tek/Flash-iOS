/*
 * SourceTrials.swift — "What made it say that": an answer is written again by the same model,
 * once with everything it had and once without each of its sources, one after another. What
 * each version changes is worked out in HubKit's SourceTrial; here is what an answer was
 * written from, the runs themselves, and their files.
 *
 * A web answer keeps what it was written from when it's written (the pages may be gone later).
 * A chat's reply has it in the chat: what the tools found, and the files that were sent.
 */

import Foundation
import Observation
import UIKit
import HubKit

/// The answer a trial is about.
struct TrialSpot: Identifiable, Hashable {
    let chat: UUID
    /// The same for a web answer on its own page and in the chat it's kept as.
    let key: String
    var id: String { "\(chat.uuidString)_\(key)" }
}

/// An answer, and what it was written from and with, so that it can be written again.
struct TrialStart: Codable, Hashable {
    var model: ModelRef
    /// The model's name as the reply has it.
    var label: String
    var question: String
    var answer: String
    var material: TrialMaterial
    /// Tokens the reply took, its thinking included.
    var reply: Int?
    /// How much it thinks first, and how long it may get.
    var thinks: ReasoningEffort?
    var limit: Int?
}

/// An answer being written again without its sources. Saved after every run.
struct Trial: Codable, Identifiable, Hashable {
    let id: String
    let chat: UUID
    var start: TrialStart
    /// The sources that are left out in turn.
    var tried: [Int]
    /// What came, by the source left out; 0 had them all. Empty: it had nothing to say.
    var runs: [Int: String] = [:]
    /// The model takes no temperature.
    var warm: Bool?

    var plan: [Int] { [0] + tried }
    var next: Int? { plan.first { runs[$0] == nil } }
    var isDone: Bool { next == nil }
    func source(_ n: Int) -> TrialSource? { start.material.sources.first { $0.id == n } }
}

@MainActor
@Observable
final class TrialDesk {
    static let shared = TrialDesk()
    /// Set inside the runs, so the engines can tell them from what else is asked of the phone's model.
    @TaskLocal static var isTrial = false

    private(set) var trials: [String: Trial] = [:]
    private(set) var results: [String: TrialResult] = [:]
    /// What stopped one.
    private(set) var troubles: [String: String] = [:]
    /// The one that's running, and those after it.
    private(set) var current: String?
    private(set) var line: [String] = []
    /// What it waits for right now.
    private(set) var holding: String?
    /// Every trial there is, those on disk included.
    private(set) var known: Set<String> = []

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var work: Task<String, Error>?
    /// The one that's running uses a model on the phone.
    @ObservationIgnored private var usesPhone = false
    /// When the phone's model was last wanted for something else.
    @ObservationIgnored private var wanted = Date.distantPast
    /// What there was about the chat that was deleted last, for its undo.
    @ObservationIgnored private var gone: (chat: UUID, files: Task<[URL: Data], Never>)?
    private var hub: HubServices { .shared }

    private init() {
        guard !UIDemo.isOn else { return }
        known = Set(Self.files(Self.started).filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) })
    }

    // MARK: files

    nonisolated private static let started = "trials"
    /// What web answers were written from.
    nonisolated private static let kept = "trial-sources"
    nonisolated private static func file(_ folder: String, _ name: String) -> URL { HubPaths.dir(folder).appendingPathComponent(name + ".json") }
    nonisolated private static func files(_ folder: String) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: HubPaths.dir(folder).path)) ?? [] }

    /// The newest ones stay.
    nonisolated private static func prune(_ folder: String, to most: Int) {
        let all = (try? FileManager.default.contentsOfDirectory(at: HubPaths.dir(folder), includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        guard all.count > most else { return }
        let dated = all.map { (url: $0, at: (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
        for f in dated.sorted(by: { $0.at < $1.at }).prefix(all.count - most) { try? FileManager.default.removeItem(at: f.url) }
    }

    private func save(_ t: Trial) {
        known.insert(t.id)
        guard !UIDemo.isOn else { return }
        do { try JSONEncoder().encode(t).write(to: Self.file(Self.started, t.id), options: .atomic) }
        catch { DiagnosticsCenter.shared.recordError("Trial", "Couldn't save it: \(error.localizedDescription)") }
        Task.detached(priority: .utility) { Self.prune(Self.started, to: 60) }
    }

    /// A web answer was written: what it was written from.
    func keep(_ s: TrialStart, as key: String, chat: UUID) {
        guard !UIDemo.isOn, !s.material.sources.isEmpty else { return }
        let url = Self.file(Self.kept, TrialSpot(chat: chat, key: key).id)
        Task.detached(priority: .utility) {
            try? JSONEncoder().encode(s).write(to: url, options: .atomic)
            Self.prune(Self.kept, to: 60)
        }
    }

    /// Reads a trial that was made before.
    func open(_ id: String) async {
        guard trials[id] == nil, known.contains(id) else { return }
        let url = Self.file(Self.started, id)
        let read = await Task.detached(priority: .userInitiated) { () -> (trial: Trial, result: TrialResult?)? in
            guard let d = try? Data(contentsOf: url), let t = try? JSONDecoder().decode(Trial.self, from: d) else { return nil }
            return (t, Self.result(t))
        }.value
        guard trials[id] == nil else { return }
        guard let read else { known.remove(id); return }
        results[id] = read.result
        trials[id] = read.trial
    }

    /// Chats were deleted: what belongs to them goes too. With `undo` it can come back.
    func forget(_ chats: [UUID], undo: Bool = false) {
        let ids = Set(chats.map(\.uuidString))
        for id in Array(trials.keys) where ids.contains(String(id.prefix(36))) { drop(id) }
        known = known.filter { !ids.contains(String($0.prefix(36))) }
        guard !UIDemo.isOn else { return }
        let files = Task.detached(priority: .utility) { () -> [URL: Data] in
            var had: [URL: Data] = [:]
            for folder in [Self.started, Self.kept] {
                for f in Self.files(folder) where ids.contains(String(f.prefix(36))) {
                    let url = HubPaths.dir(folder).appendingPathComponent(f)
                    if undo { had[url] = try? Data(contentsOf: url) }
                    try? FileManager.default.removeItem(at: url)
                }
            }
            return had
        }
        gone = undo ? chats.first.map { (chat: $0, files: files) } : nil
    }

    /// A deleted chat is back.
    func back(_ chat: UUID) {
        guard let was = gone, was.chat == chat else { return }
        gone = nil
        Task {
            let had = await was.files.value
            guard !had.isEmpty, hub.store.conversation(chat) != nil else { return }
            await Task.detached(priority: .utility) { for (url, d) in had { try? d.write(to: url, options: .atomic) } }.value
            for url in had.keys where url.deletingLastPathComponent().lastPathComponent == Self.started { known.insert(url.deletingPathExtension().lastPathComponent) }
        }
    }

    private func drop(_ id: String) {
        stop(id)
        trials[id] = nil
        results[id] = nil
        troubles[id] = nil
    }

    // MARK: what an answer was written from

    /// Where a reply's trial is found.
    static func spot(_ chat: UUID, _ i: Int, _ msgs: [Message]) -> TrialSpot {
        var k = i
        while k > 0, msgs[k - 1].role != .user {
            k -= 1
            if let c = msgs[k].toolCalls.first(where: { $0.id.hasPrefix("answer-") }) { return TrialSpot(chat: chat, key: c.id) }
        }
        return TrialSpot(chat: chat, key: msgs[i].id.uuidString)
    }

    /// A finished reply that something was looked up for, or that came with files.
    static func canTry(_ i: Int, in msgs: [Message]) -> Bool {
        let m = msgs[i]
        guard m.role == .assistant, m.modelLabel != nil, m.research == nil, m.toolCalls.isEmpty, !m.saysNothing, !m.text.isEmpty,
              !m.parts.contains(where: { if case .artifact = $0 { return true }; return false }) else { return false }
        var k = i
        while k > 0, msgs[k - 1].role != .user {
            k -= 1
            if msgs[k].toolResults.contains(where: { !$0.isError && TrialMaterial.isSource($0.name) }) { return true }
        }
        return !sent(before: k, in: msgs).isEmpty
    }

    /// The files that came with the question, or with one shortly before it.
    private static func sent(before k: Int, in msgs: [Message]) -> [Attachment] {
        var out: [Attachment] = [], asked = 0
        for m in msgs[..<k].reversed() where m.role == .user {
            out = m.attachments + out
            asked += 1
            if asked == 4 { break }
        }
        return out
    }

    /// The message of the reply itself.
    private static func place(of spot: TrialSpot, in msgs: [Message]) -> Int? {
        for i in msgs.indices.reversed() where canTry(i, in: msgs) && Self.spot(spot.chat, i, msgs) == spot { return i }
        return nil
    }

    /// What the answer was written from and with. Throws when that can't be put together again.
    func start(_ spot: TrialSpot) async throws -> TrialStart {
        // a chat that was split off another has its web answers too
        let key = spot.key, own = spot.id
        let read = await Task.detached(priority: .userInitiated) { () -> TrialStart? in
            guard key.hasPrefix("answer-") else { return nil }
            var url = Self.file(Self.kept, own)
            if !FileManager.default.fileExists(atPath: url.path) {
                guard let f = Self.files(Self.kept).first(where: { $0.hasSuffix("_\(key).json") }) else { return nil }
                url = HubPaths.dir(Self.kept).appendingPathComponent(f)
            }
            return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(TrialStart.self, from: $0) }
        }.value
        if let read { try check(spot.chat, read.model); return read }

        guard let conv = hub.store.conversation(spot.chat), let at = Self.place(of: spot, in: conv.messages),
              let asked = conv.messages[..<at].lastIndex(where: { $0.role == .user }) else { throw ProviderError("That answer isn’t there any more.") }
        let reply = conv.messages[at], question = conv.messages[asked]
        let name = ModelTitle.short(reply.modelLabel ?? "The model")
        if hub.providers.localModels.isEmpty { await hub.providers.refreshLocalModels() }   // right after the app was opened
        guard let ref = model(of: reply, in: conv) else { throw ProviderError("\(name) isn’t there any more.") }
        try check(spot.chat, ref)

        var sources = TrialMaterial.sources(of: Array(conv.messages[(asked + 1)..<at])) { hub.tools.doneText(for: $0) }
        let found = !sources.isEmpty, looks = hub.providers.takesImages(ref)
        for a in Self.sent(before: at, in: conv.messages) {
            let n = sources.count + 1
            if a.kind == .image, looks { sources.append(TrialSource(id: n, title: a.displayName, text: "", picture: a)); continue }
            var text = a.kind == .text ? AttachmentStore.data(a).map { String(decoding: $0.prefix(400_000), as: UTF8.self) } : AttachmentText.cached(a)
            if text == nil {
                await SentFrom.$now.withValue(Seal.from(spot.chat)) { await AttachmentText.prepare(a) }
                text = AttachmentText.cached(a)
            }
            guard let text, text.contains(where: { !$0.isWhitespace }) else { continue }
            sources.append(TrialSource(id: n, title: a.displayName, place: a.kind == .pdf ? "PDF" : "", text: "[\(n)] \(a.displayName)\n\(text)"))
        }
        guard !sources.isEmpty else { throw ProviderError("There’s nothing it was written from that could be left out.") }

        // how it's asked: like the chat asks, without tools, with what they found in the question
        var plain = conv
        plain.toolsEnabled = false
        plain.messages = Array(conv.messages[...asked])   // what's remembered and taught is picked by what's asked
        let isPC = PCLink.shared.runs(ref)
        var phone: PhoneModel?
        if !isPC {
            let resolved = try ProviderFactory.make(ref, providers: hub.providers, engine: hub.engine)
            phone = PhoneModel(resolved.provider)
        }
        let context = isPC ? PCProvider.contextTokens : phone?.context
        let said = conv.messages[..<asked].filter { ($0.role == .user || $0.role == .assistant) && $0.toolCalls.isEmpty && !$0.text.isEmpty }
        let before = said.suffix(6).drop(while: { $0.role == .assistant })
        let words = sources.contains { !$0.text.isEmpty }
        let material = TrialMaterial(system: ChatRunner.systemPrompt(plain, for: ref, withTime: context == nil, smallContext: context != nil),
                                     before: before.map { TrialMaterial.Turn(asked: $0.role == .user, text: $0.text) },
                                     opening: !words ? question.text : question.text + (found ? "\n\nWhat was looked up for this:\n<found>\n" : "\n\nThe files:\n<found>\n"),
                                     closing: words ? "\n</found>" : "", sources: sources)
        // a model on the phone thinks only when it did the first time: seven times that would take very long
        let thinks: ReasoningEffort? = context != nil && reply.reasoning.isEmpty ? .off : HubSettings.reasoning
        let limit = context.map { $0 >= 8192 ? ContextWindow.replyTokens($0) : SourceReading.reply(context: $0) }
        return TrialStart(model: ref, label: reply.modelLabel ?? "", question: question.text, answer: reply.text,
                          material: material.fitting(Self.room(material, context: context, reply: limit, pace: phone?.pace), question: question.text),
                          reply: reply.usage?.outputTokens, thinks: thinks, limit: limit)
    }

    /// A chat that was sealed since then doesn't go to the cloud model that wrote in it before.
    private func check(_ chat: UUID, _ ref: ModelRef) throws {
        let c = hub.store.conversation(chat)
        if !Seal.may(c, ref) || c?.isDark == true { throw ProviderError(Sealing.word) }
    }

    /// Tokens a run may be: what the model holds, and on the phone what it reads in half a minute.
    private static func room(_ m: TrialMaterial, context: Int?, reply: Int?, pace: ModelPace?) -> Int {
        guard let context else { return 60_000 }
        let whole = context - (reply ?? 0) - 48
        guard let pace else { return whole }
        let bare = TrialMaterial(system: m.system, before: m.before, opening: m.opening, closing: m.closing, sources: [])
        let used = TokenCount.estimate(m.system) + 32 + TokenCount.estimate(bare.messages())
        return min(whole, used + max(1_500, min(6_000, Int(min(pace.reads, 10_000) * 30))))
    }

    /// The model that wrote a reply, while the app still has it. Never another one. The phone's and
    /// the PC's come first: what they were asked doesn't go to an account with a model of that name.
    private func model(of reply: Message, in conv: Conversation) -> ModelRef? {
        guard let label = reply.modelLabel, !label.isEmpty else { return nil }
        let p = hub.providers
        if label == "Apple Intelligence" { return p.appleModel }
        if p.localModels.contains(where: { $0.name == label }) { return ModelRef(providerId: ProviderStore.onDeviceId, model: label) }
        if let pc = PCLink.shared.ref, pc.model == label { return pc }
        if let m = conv.model, m.model == label { return m }
        // the same name with two accounts: it isn't known which of them it was
        let accounts = p.cloudProviders.filter { $0.enabled && $0.models.contains(label) }
        return accounts.count == 1 ? ModelRef(providerId: accounts[0].id, model: label) : nil
    }

    // MARK: what it takes

    /// Said before anything runs.
    struct Offer {
        var sources: [TrialSource]
        /// "7 runs with Qwen4 35B"
        var runs: String
        /// "Stays on your phone, about 6 minutes", "Goes to Claude, about 4¢"
        var line: String
    }

    func offer(_ s: TrialStart) -> Offer {
        let tried = s.material.tried(for: s.answer)
        let u = s.material.usage(trying: tried.map(\.id), reply: max(SendPlan.tokens(s.answer) + 60, s.reply ?? 0))
        let place = WhereItGoes.place(of: s.model, hub.providers)
        var cost: Double?
        if case .cloud = place, let p = hub.providers.provider(s.model.providerId), !p.isPlan {
            cost = SpendLedger.shared.price(providerId: p.id, model: s.model.model, host: URL(string: p.baseURL)?.host())?.cost(u)
        }
        var line = SendPlan(place: place, cost: cost).text
        if case .cloud = place, cost == nil, hub.providers.provider(s.model.providerId)?.isPlan == false { line += ", no price known" }
        if case .phone = place, let r = try? ProviderFactory.make(s.model, providers: hub.providers, engine: hub.engine), let pace = PhoneModel(r.provider)?.pace {
            line += ", " + NightPlan.about(Double(u.inputTokens) / max(1, pace.reads) + Double(u.outputTokens) / max(0.5, pace.writes))
        }
        return Offer(sources: tried, runs: "\(tried.count + 1) runs with \(ModelTitle.short(s.label))", line: line)
    }

    // MARK: running

    func begin(_ spot: TrialSpot, _ s: TrialStart) {
        let t = Trial(id: spot.id, chat: spot.chat, start: s, tried: s.material.tried(for: s.answer).map(\.id))
        drop(t.id)   // the one before it, when it's run again
        trials[t.id] = t
        save(t)
        goOn(t.id)
    }

    /// Starts it, or goes on where it was stopped.
    func goOn(_ id: String) {
        guard let t = trials[id], !t.isDone, current != id, !line.contains(id) else { return }
        troubles[id] = nil
        BackgroundRun.requestNotifications()
        line.append(id)
        next()
    }

    func stop(_ id: String) {
        line.removeAll { $0 == id }
        if current == id { task?.cancel() }
    }

    /// A chat was sealed: what a cloud model writes for it stops.
    func sealed(_ chat: UUID) {
        for t in Array(trials.values) where t.chat == chat && isRunning(t.id) && !Seal.may(hub.store.conversation(chat), t.start.model) { stop(t.id) }
    }

    func isRunning(_ id: String) -> Bool { current == id || line.contains(id) }

    /// How it's going: "Run 3 of 7, without Wikipedia". Nil when it isn't.
    func status(_ id: String) -> String? {
        guard isRunning(id), let t = trials[id] else { return nil }
        guard current == id else { return "Waiting for its turn" }
        if let holding { return holding }
        guard let n = t.next, let at = t.plan.firstIndex(of: n) else { return "Comparing" }
        let run = "Run \(at + 1) of \(t.plan.count)"
        return n == 0 ? run : "\(run), without \(t.source(n)?.name ?? "one")"
    }

    /// What came of it, in one line.
    func summary(_ id: String) -> String? {
        guard trials[id]?.isDone == true, let r = results[id] else { return nil }
        switch r.verdict {
        case .anyway: return "It would have said this anyway"
        case .unsteady: return "It answers differently each time"
        case .depends:
            let n = Set(r.effects.values.flatMap(\.keys)).count, all = r.compared.count
            return n == 1 ? "1 of \(all) sentences depends on a source" : "\(n) of \(all) sentences depend on a source"
        }
    }

    /// What the runs so far come to.
    nonisolated private static func result(_ t: Trial) -> TrialResult? {
        let without = t.runs.filter { $0.key != 0 && !$0.value.isEmpty }
        guard let again = t.runs[0], !again.isEmpty, !without.isEmpty else { return nil }
        return TrialResult(answer: t.start.answer, again: again, without: without)
    }

    private func next() {
        guard task == nil, let id = line.first else { return }
        line.removeFirst()
        current = id
        task = Seal.work(trials[id]?.chat) { [self] in
            await run(id)
            task = nil
            current = nil
            holding = nil
            next()
        }
    }

    private func run(_ id: String) async {
        guard let s = trials[id]?.start else { return }
        let isPC = PCLink.shared.runs(s.model), isHere = !isPC && JournalMind.isPrivate(s.model)
        // on the phone it goes on in the background as far as iOS allows; in the cloud that needs a little time
        let time = isHere ? nil : BackgroundRun.moreTime("trial")
        usesPhone = isHere
        defer { usesPhone = false }
        if isHere { BackgroundWork.shared.begin("trial", title: "What made it say that") }
        var well = true
        do {
            // the phone doesn't stand in: it has to be the same model
            if isPC, !(await PCLink.shared.ready()) { throw Stopped(Trouble(.pcOff)) }
            if isHere, hub.providers.localModels.isEmpty { await hub.providers.refreshLocalModels() }   // right after the app was opened
            let resolved = try ProviderFactory.make(s.model, providers: hub.providers, engine: hub.engine)
            guard resolved.label == s.label else { throw ProviderError("\(ModelTitle.short(s.label)) isn’t there any more.") }
            while let t = trials[id], let n = t.next {
                try check(t.chat, s.model)
                if isHere { BackgroundWork.shared.progress(Double(t.runs.count) / Double(t.plan.count), subtitle: "Run \(t.runs.count + 1) of \(t.plan.count)") }
                let said = try await version(of: id, without: n == 0 ? nil : n, with: resolved.provider, isHere: isHere, isPC: isPC)
                guard var now = trials[id] else { break }
                now.runs[n] = said
                let done = now
                let result = await Task.detached(priority: .userInitiated) { Self.result(done) }.value
                guard trials[id] != nil else { break }
                trials[id]?.runs[n] = said
                results[id] = result
                if let t = trials[id] { save(t) }
            }
        } catch {
            if !Task.isCancelled, trials[id] != nil {
                well = false
                let what = Trouble.from(error)?.line ?? error.localizedDescription
                troubles[id] = what
                DiagnosticsCenter.shared.recordError("Trial", what)
            }
        }
        if isHere { BackgroundWork.shared.end("trial", success: well) }
        time?()
        if !Task.isCancelled, let t = trials[id], let said = troubles[id] ?? summary(id), UIApplication.shared.applicationState != .active {
            BackgroundRun.notifyDone(said, chat: t.chat, well: well, onCard: false)   // the card may be following a reply
        }
    }

    /// One version of the answer. When the phone's model is wanted for something else in the
    /// middle of it, it's written again from its start afterwards.
    private func version(of id: String, without n: Int?, with provider: ChatProvider, isHere: Bool, isPC: Bool) async throws -> String {
        var broken = 0, silent = false
        while true {
            if isHere || isPC { try await turn(isHere) }
            let began = Date(), before = wanted
            let w = Task { () async throws -> String in
                try await TrialDesk.$isTrial.withValue(true) { try await self.write(id, without: n, with: provider) }
            }
            if isHere { work = w }   // a run in the cloud is paid for: it doesn't stop for the phone's model
            let said = await withTaskCancellationHandler { await w.result } onCancel: { w.cancel() }
            work = nil
            try Task.checkCancellation()
            switch said {
            case .success(let text):
                if !text.isEmpty { return text }
                // nothing came: once more, and then it had nothing to say without that source
                if silent {
                    guard n == nil else { return "" }
                    throw ProviderError(Agent.silence(Message(role: .assistant, parts: []), trials[id].map { ModelTitle.short($0.start.label) }))
                }
                silent = true
            case .failure(let error):
                if wanted != before { continue }
                // the app was left, and the connection broke: once more, now that it's back
                guard !isHere, broken < 2, LeftOff.shared.wasLeft(since: began) else { throw error }
                broken += 1
                await LeftOff.shared.front()
                try Task.checkCancellation()
            }
        }
    }

    private func write(_ id: String, without n: Int?, with provider: ChatProvider) async throws -> String {
        guard let t = trials[id] else { throw CancellationError() }
        let s = t.start
        var warm = t.warm == true
        while true {
            // no chance in the choice of words, as far as the model can do without
            let least = provider is ForgeProvider ? 0.2 : 0
            let request = ChatRequest(model: s.model.model, system: s.material.system, messages: s.material.messages(without: n), maxTokens: s.limit,
                                      temperature: warm ? nil : least, reasoning: s.thinks)
            var raw = ""
            do {
                for try await ev in provider.stream(request) {
                    try Task.checkCancellation()
                    raw.collect(ev)
                }
                try Task.checkCancellation()
            } catch let e as ProviderError where e.status == 400 && !warm {
                warm = true
                trials[id]?.warm = true
                continue
            }
            if let r = raw.range(of: "</think>", options: .backwards) { raw = String(raw[r.upperBound...]) }
            return s.material.system.contains("RELATED:") ? AnswerSession.answerPart(raw) : raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    // MARK: making room

    /// The phone's model is writing for a trial right now.
    var isOnPhone: Bool { usesPhone && holding == nil }

    private var isWanted: Bool {
        if hub.runner.isRunning || PhoneWork.isTaken || TalkMaker.shared.making != nil { return true }
        if QuizStore.shared.making.values.contains(where: { $0.problem == nil }) { return true }
        return hub.router.answers.values.contains { $0.isRunning }
    }

    /// A model on the phone is at work, and it isn't this: a comparison, a page that was asked about.
    /// Not believed for ever, should one have ended without saying so. What the app does by itself
    /// ends when this starts, so it isn't waited for.
    private var isWriting: Bool {
        ModelActivity.shared.phase != nil && Date().timeIntervalSince(ModelActivity.shared.since) < 180 && !Tonight.shared.isRunning && !WorkAhead.shared.isBusy
    }

    /// Waits until nothing else wants the model and the phone isn't hot.
    private func turn(_ isHere: Bool) async throws {
        while true {
            try Task.checkCancellation()
            let waits: String?
            if isWanted || isHere && isWriting || Date().timeIntervalSince(wanted) < 4 { waits = "Waiting for its turn" }
            else if isHere, PhoneState.now.heat >= .hot { waits = "Letting the phone cool down" }
            else { waits = nil }
            if holding != waits { holding = waits }
            if waits == nil { return }
            try await Task.sleep(for: .seconds(1))
        }
    }

    /// The phone's model is wanted for something else: the version in hand ends first (WorkAhead).
    func giveWay() async {
        guard !Self.isTrial, let w = work else { return }
        wanted = Date()
        w.cancel()
        _ = await w.result
    }
}

extension TrialSource {
    /// "Wikipedia" for a page, a file's own name.
    @MainActor var name: String { url.hasPrefix("http") && !place.isEmpty ? SourceChip.name(place) : title }
    var isOffline: Bool { url.hasPrefix("zim://") }
}
