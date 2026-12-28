// Tonight — what the phone does while its owner sleeps: research, reading a long document,
// learning how they write, the answers of an exam. One job after another, with the app open and
// the phone charging. An exam can also be answered right away, by itself.
// Every job is saved in small steps. If they pick the phone up and ask something, the step
// in hand stops for it and is done again afterwards.

import Foundation
import Observation
import HubKit

struct NightJob: Codable, Identifiable, Hashable {
    enum Work: Codable, Hashable {
        case research(String)
        case read(Attachment)
        case learn
        /// a new model and the one in use answer the questions of an exam (ExamStore)
        case exam(UUID)
    }
    enum State: Codable, Hashable { case waiting, done, failed(String) }

    var id = UUID()
    var work: Work
    var isOn = true
    var state = State.waiting
    /// Research: the chat its report is in.
    var chat: UUID?
    var finished: Date?
    /// Its result was opened.
    var seen: Bool?
}

@MainActor
@Observable
final class Tonight {
    static let shared = Tonight()
    /// Set inside the work done here, so the engines can tell it from the user's own.
    @TaskLocal static var isNight = false

    private(set) var jobs: [NightJob] = [] { didSet { save() } }
    private(set) var current: UUID?
    private(set) var isRunning = false
    private(set) var waiting: NightRules.Wait?
    /// The current job's progress, 0...1, and what it's doing.
    private(set) var part = 0.0
    private(set) var doing: String?
    private(set) var began: Date?

    /// Only these run, by day: the rest of the list waits for the night.
    private(set) var only: Set<UUID>?
    private var night: Task<Void, Never>?
    @ObservationIgnored private var lengths: [UUID: Double] = [:]
    private var step: Task<Void, Error>?
    /// When the user last asked the phone's model for something.
    private var interrupted = Date.distantPast
    private var file: URL { HubPaths.root.appendingPathComponent("tonight.json") }

    private init() {
        guard !UIDemo.isOn else { return }
        jobs = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([NightJob].self, from: $0) } ?? []
    }

    private func save() {
        guard !UIDemo.isOn else { return }
        do { try JSONEncoder().encode(jobs).write(to: file, options: .atomic) }
        catch { DiagnosticsCenter.shared.recordError("Tonight", "Couldn't save the list: \(error.localizedDescription)") }
    }

    // MARK: The list

    func add(_ work: NightJob.Work) {
        guard !jobs.contains(where: { $0.work == work && $0.state == .waiting }) else { return }
        // finished ones go once there's a new night to plan
        jobs.removeAll { $0.state == .done }
        jobs.append(NightJob(work: work))
    }
    func remove(_ id: UUID) { if id != current { jobs.removeAll { $0.id == id } } }
    func set(_ id: UUID, on: Bool) { change(id) { $0.isOn = on } }

    /// Its result was opened: Home stops pointing at it.
    func seen(_ id: UUID) { change(id) { $0.seen = true } }
    func seen(chat: UUID) { if let j = jobs.first(where: { $0.chat == chat && $0.state == .done && $0.seen != true }) { seen(j.id) } }

    /// An exam's answers, right away or with the rest of the list.
    func examine(_ round: UUID, now: Bool) {
        let work = NightJob.Work.exam(round)
        jobs.removeAll { $0.work == work && $0.id != current }
        guard now else { add(work); return }
        let j = NightJob(work: work)
        if !jobs.contains(where: { $0.work == work }) { jobs.append(j) }
        if isRunning { only?.insert(j.id) } else { start(only: [j.id]) }   // it's next
    }
    /// It was deleted, or goes on without the rest.
    func drop(exam round: UUID) {
        let work = NightJob.Work.exam(round)
        if let j = jobs.first(where: { $0.id == current }), j.work == work { if only == nil { step?.cancel() } else { stop() } }
        jobs.removeAll { $0.work == work && $0.id != current }
    }
    func job(exam round: UUID) -> NightJob? { jobs.first { $0.work == .exam(round) } }
    /// Exams that were dropped while they were being answered.
    private func tidy() { jobs.removeAll(where: isDropped) }
    private func isDropped(_ j: NightJob) -> Bool {
        guard case .exam(let id) = j.work, j.state != .done else { return false }
        return ExamStore.shared.round(id)?.isAnswered ?? true
    }

    private func change(_ id: UUID, _ f: (inout NightJob) -> Void) {
        if let i = jobs.firstIndex(where: { $0.id == id }) { f(&jobs[i]) }
    }

    /// What will run: switched on and not done. One that failed gets another go.
    var planned: [NightJob] { jobs.filter { $0.isOn && $0.state != .done && (only?.contains($0.id) ?? true) } }

    /// Seconds a job needs on this phone, or nil when it can't run (no model for it).
    func seconds(_ j: NightJob) -> Double? {
        switch j.work {
        case .research: return HubServices.shared.nightModel()?.plan.seconds
        case .read(let a):
            guard let m = readingModel(), let b = BookShelf.book(a) else { return nil }
            return b.seconds(at: m.pace)
        case .learn: return MyStyle.shared.seconds()
        case .exam(let id): return ExamStore.shared.seconds(id)
        }
    }

    var seconds: Double { planned.compactMap(seconds).reduce(0, +) }

    /// The whole night, 0...1, by how long each job should take.
    var progress: Double {
        let all = jobs.filter { $0.isOn && (only?.contains($0.id) ?? true) }
        guard !all.isEmpty else { return 0 }
        // worked out once a night: it's asked for every second, and goes through every model
        let t = all.map { j in
            if let s = lengths[j.id] { return s }
            let s = max(60, seconds(j) ?? 60)
            lengths[j.id] = s
            return s
        }
        let done = zip(all, t).reduce(0) { $0 + ($1.0.state == .done ? $1.1 : $1.0.id == current ? $1.1 * part : 0) }
        return min(1, done / t.reduce(0, +))
    }

    // MARK: Running

    func start(only some: Set<UUID>? = nil) {
        // the night begins while an exam is being answered: the rest of the list comes after it
        if isRunning, some == nil, only != nil { only = nil; lengths = [:]; return }
        guard !isRunning else { return }
        only = some
        guard !planned.isEmpty else { only = nil; return }
        isRunning = true
        lengths = [:]
        began = Date()
        BackgroundRun.requestNotifications()
        BackgroundWork.shared.begin("tonight", title: only == nil ? "Working overnight" : "Your exam")   // also keeps the screen on
        night = Task {
            await Tonight.$isNight.withValue(true) { await self.run() }
            self.isRunning = false
            self.only = nil
            self.current = nil
            self.doing = nil
            self.waiting = nil
            self.night = nil
            self.tidy()
            BackgroundWork.shared.end("tonight", success: true)
            ModelActivity.post(nil)
        }
    }

    func stop() {
        night?.cancel()
        step?.cancel()
        if let id = current, case .research? = jobs.first(where: { $0.id == id })?.work { HubServices.shared.runner.stop() }
    }

    /// The user wants the phone's model: the step in hand ends first, and is done again later.
    func giveWay() async {
        guard isRunning, !Self.isNight else { return }
        interrupted = Date()
        guard let s = step else { return }
        s.cancel()
        _ = await s.result
    }

    private func run() async {
        var had: Set<UUID> = []
        while let j = planned.first(where: { !had.contains($0.id) }) {
            guard !Task.isCancelled else { return }
            had.insert(j.id)
            current = j.id
            part = 0
            doing = nil
            do {
                switch j.work {
                case .research(let q): try await research(j, q)
                case .read(let a): try await read(a)
                case .learn: try await learn()
                case .exam(let id): try await examine(id)
                }
                change(j.id) { $0.state = .done; $0.finished = Date() }
                if only == nil { RoutineWatch.shared.ready(.night, id: j.id.uuidString, Self.done(j.work), plain: "Something the phone worked on overnight is done.") }
            } catch {
                if Task.isCancelled { return }   // stopped by hand: it stays on the list
                if isDropped(j) { jobs.removeAll { $0.id == j.id }; continue }
                DiagnosticsCenter.shared.recordError("Tonight", error.localizedDescription)
                change(j.id) { $0.state = .failed(error.localizedDescription) }
            }
        }
    }

    private static func done(_ w: NightJob.Work) -> String {
        switch w {
        case .research(let q): "The overnight research is done: “\(q)”."
        case .read(let a): "“\(a.displayName)” was read overnight."
        case .learn: "The phone learned how its owner writes, overnight."
        case .exam: "An exam for models is ready to judge."
        }
    }

    /// Runs one step, again from its start if the user needed the model meanwhile.
    private func attempt(_ work: @escaping @MainActor @Sendable () async throws -> Void) async throws {
        while true {
            try Task.checkCancellation()
            // a minute's peace after they last used it
            while Date().timeIntervalSince(interrupted) < 60 || HubServices.shared.runner.isRunning || PhoneWork.isMaking { try await Task.sleep(for: .seconds(3)) }
            let before = interrupted
            let s = Task { try await work() }
            step = s
            defer { step = nil }
            do {
                try await withTaskCancellationHandler { try await s.value } onCancel: { s.cancel() }
                return
            } catch {
                if Task.isCancelled { throw CancellationError() }
                guard interrupted != before else { throw error }
            }
        }
    }

    private func ready() async throws {
        try await NightRules.untilReady(overnight: only == nil) { self.waiting = $0 }
    }

    private func research(_ j: NightJob, _ question: String) async throws {
        let runner = HubServices.shared.runner
        while runner.isRunning || TrialDesk.shared.isOnPhone { try await Task.sleep(for: .seconds(3)) }
        if let c = j.chat, ResearchCenter.shared.run?.chat == c {
            runner.resumeResearch()
        } else {
            guard let chat = runner.startNight(question) else { throw ProviderError("There's no model on this phone that can do this.") }
            change(j.id) { $0.chat = chat }
        }
        while runner.isRunning {
            if let r = ResearchCenter.shared.run { part = r.progress }
            doing = ResearchCenter.shared.status
            waiting = ResearchCenter.shared.waiting
            try await Task.sleep(for: .seconds(1))
        }
        try Task.checkCancellation()
        // still there: it stopped before it was done
        if let r = ResearchCenter.shared.run, r.chat == jobs.first(where: { $0.id == j.id })?.chat {
            throw ProviderError(r.job.lastError ?? "The research stopped early. It can be carried on.")
        }
    }

    /// Reading is mostly prompt, so the pace matters more than the size.
    private func readingModel() -> (model: LocalModel, pace: ModelPace)? {
        let all = HubServices.shared.providers.localModels.filter { $0.fit.runs }.map { m -> (model: LocalModel, pace: ModelPace) in
            let tps = ModelSpeeds.measured(m.speedKey) ?? ModelFit.tokensPerSecond(m.spec, on: DeviceProfile.current) ?? 0
            return (m, ModelPace(writes: tps, streamed: m.engine == .flashMoE))
        }.filter { $0.pace.writes > 0 }
        // the largest that reads at least 60 tokens a second (100 pages in about half an hour)
        return all.filter { $0.pace.reads >= 60 }.max { ($0.model.spec.totalParams ?? 0) < ($1.model.spec.totalParams ?? 0) }
            ?? all.max { $0.pace.reads < $1.pace.reads }
    }

    private func read(_ a: Attachment) async throws {
        guard var book = BookShelf.book(a) else { throw ProviderError("\(a.displayName) has no text to read. It may be a scan.") }
        guard let m = readingModel() else { throw ProviderError("There's no model on this phone that can do this.") }
        let resolved = try ProviderFactory.make(ModelRef(providerId: ProviderStore.onDeviceId, model: m.model.name),
                                                providers: HubServices.shared.providers, engine: HubServices.shared.engine)
        let once = OneShot(provider: resolved.provider, model: m.model.name)
        var failures = 0
        while !book.isDone {
            try await ready()
            part = book.progress
            doing = book.hasPages ? "Page \(book.page) of \(book.pages)" : "Reading \(book.title)"
            let now = book
            let next = Box<BookNotes>()
            do {
                try await attempt {
                    next.value = try await BookNotes.advance(now) { system, prompt, limit in try await once.ask(prompt, system: system, maxTokens: limit) }
                }
                if let n = next.value { book = n }
                failures = 0
            } catch {
                if Task.isCancelled { throw CancellationError() }
                failures += 1
                if failures >= 6 { throw error }   // it's the model, not the page
                if failures.isMultiple(of: 2) { book.skip() }
            }
            BookShelf.save(book, for: a)
        }
    }

    private func learn() async throws {
        try await attempt {
            try await MyStyle.shared.learn(ready: { try await self.ready() }) { p, what in self.part = p; self.doing = what }
        }
    }

    /// One question after another; each answer is kept as it comes.
    private func examine(_ id: UUID) async throws {
        let exams = ExamStore.shared, hub = HubServices.shared
        if hub.providers.localModels.isEmpty { await hub.providers.refreshLocalModels() }
        while let a = try exams.next(id) {
            if let r = exams.round(id) { part = Double(r.answers) / Double(max(1, r.pairs.count * 2)) }
            doing = "\(a.name), \(a.number) of \(a.count)"
            if WhereItGoes.place(of: a.ref, hub.providers) == .phone {
                try await ready()
                try await attempt { try await exams.ask(a, in: id) }
            } else {
                try await exams.ask(a, in: id)   // it isn't in anyone's way, and asking twice would cost twice
            }
        }
        if only != nil { exams.say(id) }
    }

    /// The pictures CI takes: a night's list, at work or done.
    func demo(running: Bool = false, done: Bool = false, report: UUID? = nil) {
        jobs = [NightJob(work: .research("Can a phone run a 35B model well?"), chat: report),
                NightJob(work: .read(Attachment(kind: .pdf, mimeType: "application/pdf", fileName: "demo.pdf", displayName: "Car manual.pdf", byteCount: 1)), isOn: true),
                NightJob(work: .learn, isOn: running || done)]
        if done { for i in jobs.indices { jobs[i].state = .done; jobs[i].finished = Calendar.current.date(bySettingHour: 6, minute: 12, second: 0, of: Date()) } }
        guard running else { return }
        isRunning = true
        current = jobs[0].id
        part = 0.7
        doing = "Reading page 6 of 9"
    }

    private final class Box<T>: @unchecked Sendable { var value: T? }
}
