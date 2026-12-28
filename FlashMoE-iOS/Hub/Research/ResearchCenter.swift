// ResearchCenter — runs deep research one small step at a time (HubKit's Research does the
// thinking), on a cloud model or on the phone's own. The job is saved after every step, so
// heat, a dropped connection or the app being closed costs one step, not the night.

import Foundation
import Observation
import HubKit
import UIKit

/// A research job and what it runs with.
struct ResearchRun: Codable, Identifiable, Hashable {
    var job: ResearchJob
    var budget: ResearchBudget
    var model: ModelRef
    /// The chat the report goes into.
    var chat: UUID
    /// Left to run by itself: it waits for power, and is patient with websites.
    var overnight = false
    /// Set when its owner wants to know if a source changes.
    var watch: Watch?

    struct Watch: Codable, Hashable {
        var checked: Date?
        /// What the sources no longer back, as of the last check.
        var changes: [SourceWatch.Change] = []
    }

    var id: UUID { job.id }
    var progress: Double { Research.progress(job, budget) }
}

/// Research jobs on disk, one file each. Finished ones stay: they hold every quote behind
/// a report.
@MainActor
enum ResearchFiles {
    nonisolated private static func file(_ id: UUID) -> URL { HubPaths.dir("research").appendingPathComponent("\(id.uuidString).json") }

    static func save(_ run: ResearchRun) {
        opened[run.id] = nil
        do { try JSONEncoder().encode(run).write(to: file(run.id), options: .atomic) }
        catch { DiagnosticsCenter.shared.recordError("Research", "Couldn't save the research: \(error.localizedDescription)") }
    }

    nonisolated static func load(_ id: UUID) -> ResearchRun? {
        (try? Data(contentsOf: file(id))).flatMap { try? JSONDecoder().decode(ResearchRun.self, from: $0) }
    }

    /// The research behind a report on screen: asked for again with every redraw, so it's
    /// kept once read (nil: there's none).
    static func report(_ id: UUID) -> ResearchRun? {
        if UIDemo.isOn, id == UIDemo.report.id { return UIDemo.report }
        if let r = opened[id] { return r }
        let r = load(id).flatMap { $0.job.isDone ? $0 : nil }
        opened[id] = .some(r)
        return r
    }
    private static var opened: [UUID: ResearchRun?] = [:]

    static func delete(_ id: UUID) { opened[id] = nil; try? FileManager.default.removeItem(at: file(id)) }

    /// Reads every job there is: away from the main thread.
    nonisolated private static func all() -> [ResearchRun] {
        let files = (try? FileManager.default.contentsOfDirectory(at: HubPaths.dir("research"), includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }.compactMap(load)
    }

    /// The newest job that was started and never finished.
    static func unfinished() async -> ResearchRun? {
        await Task.detached(priority: .utility) { all().filter { !$0.job.isDone }.max { $0.job.created < $1.job.created } }.value
    }

    static func watched() async -> [ResearchRun] {
        await Task.detached(priority: .utility) { all().filter { $0.job.isDone && $0.watch != nil } }.value
    }
}

@MainActor
@Observable
final class ResearchCenter {
    static let shared = ResearchCenter()

    /// The job that's running, or the last one that stopped before it was done.
    private(set) var run: ResearchRun?
    private(set) var isRunning = false
    /// What it's waiting for right now.
    private(set) var waiting: NightRules.Wait?

    /// Finds a job the app was closed on.
    func restore() async {
        guard run == nil, !UIDemo.isOn, let was = await ResearchFiles.unfinished(), run == nil else { return }
        run = was
    }

    /// Stop offering to carry on with an unfinished job.
    func forget() {
        guard !isRunning, let r = run else { return }
        ResearchFiles.delete(r.id)
        run = nil
    }

    /// One line on what it's doing: "Reading bbc.co.uk".
    var status: String? {
        guard isRunning, let r = run else { return nil }
        switch waiting {
        case .tooHot: return "Letting the phone cool down"
        case .unplugged: return "Waiting for the charger"
        case .lowBattery: return "Waiting: battery low"
        case .offline: return "Waiting for a connection"
        case nil: return Research.status(r.job, r.budget)
        }
    }

    /// Runs the job to the end. Throws when it's stopped, or when the model itself keeps
    /// failing; the job is then kept to carry on with later.
    func finish(_ start: ResearchRun, provider: ChatProvider, onPhone: Bool) async throws -> ResearchRun {
        var r = start
        run = r
        isRunning = true
        waiting = nil
        defer { isRunning = false; waiting = nil }
        let tools = Self.tools(provider: provider, model: r.model.model)
        var skipped = 0
        ResearchFiles.save(r)
        while !r.job.isDone {
            try Task.checkCancellation()
            if onPhone { try await waitUntilReady(overnight: r.overnight) }
            do {
                r.job = try await Research.advance(r.job, budget: r.budget, tools: tools)
                skipped = 0
            } catch is CancellationError where Task.isCancelled {
                throw CancellationError()
            } catch {
                if NightRules.isOffline(error) {
                    // no connection isn't the step's fault: wait for it to come back
                    waiting = .offline
                    try await Task.sleep(for: .seconds(r.overnight ? 60 : 8))
                    waiting = nil
                    r.job.lastError = error.localizedDescription
                    r.job.failures += 1
                    if !r.overnight, r.job.failures > 6 { throw error }
                    continue
                }
                DiagnosticsCenter.shared.log("research: \(Research.status(r.job, r.budget)) failed: \(error.localizedDescription)")
                r.job.failures += 1
                r.job.lastError = error.localizedDescription
                let tries = r.overnight ? 3 : 2
                if r.job.failures >= tries {
                    skipped += 1
                    // several steps in a row: it's the model or the search, not a page
                    if skipped >= 4 { r.job.failures = 0; keep(r); throw error }
                    Research.skip(&r.job, r.budget)
                } else {
                    try await Task.sleep(for: .seconds(r.overnight ? 20 * r.job.failures : 2))
                }
            }
            keep(r)
        }
        run = nil
        RoutineWatch.shared.ready(.report, id: r.id.uuidString, "A report is ready: “\(r.job.question)”. In short: \(r.job.answer ?? "it has no answer")",
                                  plain: "A report is ready.", isPrivate: JournalMind.isPrivate(r.model))
        return r
    }

    private func keep(_ r: ResearchRun) {
        run = r
        ResearchFiles.save(r)
    }

    private func waitUntilReady(overnight: Bool) async throws {
        try await NightRules.untilReady(overnight: overnight) { self.waiting = $0 }
    }

    // MARK: What the steps need

    static func tools(provider: ChatProvider, model: String) -> ResearchTools {
        let once = OneShot(provider: provider, model: model)
        return ResearchTools(
            ask: { system, prompt, limit in try await once.ask(prompt, system: system, maxTokens: limit) },
            search: { q in try await WebSearch.search(q, count: 8).map { ResearchHit(title: $0.title, url: $0.url, snippet: $0.snippet) } },
            read: { address in
                guard let url = URL(string: address) else { throw ProviderError("Not a web address: \(address)") }
                if let t = await AnswerSession.fetchText(url), t.count > 600 { return t }
                return try await AnswerSession.withTimeout(25) { try await HeadlessWeb.readPage(url).text }
            })
    }
}

/// Asks a model one short thing and returns what it says, without its thinking.
actor OneShot {
    let provider: ChatProvider
    let model: String
    /// Some cloud models refuse to have thinking switched off; found out on the first ask.
    private var thinks = false

    init(provider: ChatProvider, model: String) { self.provider = provider; self.model = model }

    func ask(_ prompt: String, system: String, maxTokens: Int, lively: Bool = false) async throws -> String {
        if !thinks {
            do { return try await send(prompt, system: system, maxTokens: maxTokens, reasoning: .off, lively: lively) }
            catch let e as ProviderError where e.status == 400 { thinks = true }
        }
        // the thinking counts against the limit
        return try await send(prompt, system: system, maxTokens: maxTokens * 2 + 3000, reasoning: nil, lively: lively)
    }

    private func send(_ prompt: String, system: String, maxTokens: Int, reasoning: ReasoningEffort?, lively: Bool) async throws -> String {
        var request = ChatRequest(model: model, system: system, messages: [.user(prompt)], maxTokens: maxTokens,
                                  temperature: reasoning == .off ? lively ? 0.8 : 0.3 : nil, reasoning: reasoning)
        request.lively = lively
        var text = ""
        for try await ev in provider.stream(request) {
            text.collect(ev)
        }
        try Task.checkCancellation()
        if let end = text.range(of: "</think>", options: .backwards) { text = String(text[end.upperBound...]) }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ProviderError("\(model) sent an empty reply.") }
        return text
    }
}

extension NightRules {
    /// Returns when the phone is fit to go on: cool enough, and with power for a long job.
    @MainActor static func untilReady(overnight: Bool, _ changed: (Wait?) -> Void) async throws {
        var since = Date(), now: Wait?
        while let w = wait(PhoneState.now, overnight: overnight, waiting: now, waited: Date().timeIntervalSince(since)) {
            if now != w { since = Date(); now = w; changed(w); DiagnosticsCenter.shared.log("long work waits: \(w.rawValue)") }
            ModelActivity.post(nil)
            try await Task.sleep(for: .seconds(5))
        }
        if now != nil { changed(nil) }
    }
}

extension PhoneState {
    /// The phone as it is now.
    @MainActor static var now: PhoneState {
        let d = UIDevice.current
        if !d.isBatteryMonitoringEnabled { d.isBatteryMonitoringEnabled = true }
        let p = ProcessInfo.processInfo
        let heat: Heat
        switch p.thermalState {
        case .nominal: heat = .cool
        case .fair: heat = .warm
        case .serious: heat = .hot
        case .critical: heat = .critical
        @unknown default: heat = .warm
        }
        // a simulator has no battery: count it as plugged in
        let charging = d.batteryState != .unplugged
        return PhoneState(heat: heat, charging: charging, battery: d.batteryLevel >= 0 ? Double(d.batteryLevel) : nil,
                          lowPower: p.isLowPowerModeEnabled)
    }
}

extension HubServices {
    /// The model to leave running overnight, and how long it would take.
    /// `budgets`: how thorough a run may be, best first.
    func nightModel(hours: Double = 6.5, budgets: [ResearchBudget] = [.night, .slowNight]) -> (ref: ModelRef, plan: NightPlan.Choice)? {
        let device = DeviceProfile.current
        let list = providers.localModels.map { m -> NightPlan.Candidate in
            let tps = ModelSpeeds.measured(m.speedKey) ?? ModelFit.tokensPerSecond(m.spec, on: device) ?? 0
            return .init(name: m.name, pace: ModelPace(writes: tps, streamed: m.engine == .flashMoE),
                         size: (m.spec.totalParams ?? 0) / 1e9, fits: m.fit.runs)
        }
        return NightPlan.pick(list, hours: hours, budgets: budgets).map { (ModelRef(providerId: ProviderStore.onDeviceId, model: $0.name), $0) }
    }
}
