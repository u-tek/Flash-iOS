/*
 * HealthDays.swift — sleep and steps from the Health app, for the journal. Only read, only after
 * it was switched on in the journal's settings, and only held in memory: what's here is read again
 * the next time and never written, exported, logged or shown to a cloud model (JournalHealth in
 * HubKit can't even be encoded). A build that Apple didn't sign for HealthKit doesn't offer it and
 * never asks; when the phone says no, there's simply nothing.
 */

import Foundation
import HealthKit
import HubKit
import Observation

@MainActor
@Observable
final class HealthDays {
    static let shared = HealthDays()
    /// This device has Health, and this build is signed to read it: without that iOS isn't asked at all.
    static var isThere: Bool { DiagnosticsCenter.shared.signing.has("com.apple.developer.healthkit") && HKHealthStore.isHealthDataAvailable() }

    private(set) var days = JournalHealth()
    @ObservationIgnored private let health = HKHealthStore()
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var readAt = Date.distantPast

    private init() {}

    // MARK: on and off

    /// The switch in the journal's settings. iOS asks the first time; it never says whether the answer was no.
    func turn(_ on: Bool) {
        guard on else {
            reading?.cancel()
            JournalStore.shared.settings.health = false
            show(JournalHealth())
            return
        }
        Task {
            guard Self.isThere, await Self.asked(health) else {
                AskStage.shared.say("Health can’t be read")
                return
            }
            JournalStore.shared.settings.health = true
            readAt = .distantPast
            read()
            await reading?.value
            if JournalStore.shared.settings.health, days.days.isEmpty { AskStage.shared.say("Nothing in Health yet") }
        }
    }

    /// False when it can't be asked.
    private nonisolated static func asked(_ health: HKHealthStore) async -> Bool {
        let types: Set<HKObjectType> = [HKCategoryType(.sleepAnalysis), HKQuantityType(.stepCount)]
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            health.requestAuthorization(toShare: nil, read: types) { ok, error in
                if let error { DiagnosticsCenter.shared.log("health: can't be asked (\((error as NSError).code))") }
                c.resume(returning: ok && error == nil)
            }
        }
    }

    // MARK: reading

    /// When the journal opens.
    func read() {
        guard JournalStore.shared.settings.health, Self.isThere, !UIDemo.isOn, Date().timeIntervalSince(readAt) > 120 else { return }
        readAt = Date()
        reading?.cancel()
        let c = Calendar.current, today = c.startOfDay(for: Date())
        let month = c.date(byAdding: .day, value: -31, to: today) ?? today, year = c.date(byAdding: .day, value: -400, to: today) ?? today
        let first = max(year, min(month, JournalStore.shared.entries.last.map { c.startOfDay(for: $0.at) } ?? month))
        reading = Task {
            let nights = await Self.sleep(health, from: first), walked = await Self.steps(health, from: first)
            // nothing could be read, as on a locked phone: what's here stays
            guard !Task.isCancelled, JournalStore.shared.settings.health, nights != nil || walked != nil else { return }
            show(JournalHealth(sleep: nights ?? [], steps: walked ?? [:]))
        }
    }

    private func show(_ new: JournalHealth) {
        guard new != days else { return }
        days = new
        JournalStore.shared.count()
    }

    private nonisolated static func sleep(_ health: HKHealthStore, from: Date) async -> [JournalHealth.Stretch]? {
        await withCheckedContinuation { (c: CheckedContinuation<[JournalHealth.Stretch]?, Never>) in
            let these = HKQuery.predicateForSamples(withStart: from, end: nil, options: [])
            health.execute(HKSampleQuery(sampleType: HKCategoryType(.sleepAnalysis), predicate: these, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, found, _ in
                c.resume(returning: found.map { all in all.compactMap { s in (s as? HKCategorySample).map { stretch($0) } } })
            })
        }
    }

    private nonisolated static func stretch(_ s: HKCategorySample) -> JournalHealth.Stretch {
        let kind: JournalHealth.Stretch.Kind
        switch HKCategoryValueSleepAnalysis(rawValue: s.value) {
        case .inBed: kind = .inBed
        case .awake: kind = .awake
        default: kind = .asleep   // light, deep, dreaming, or just asleep
        }
        return JournalHealth.Stretch(from: s.startDate, to: s.endDate, kind: kind)
    }

    /// Steps by the start of the day, phone and watch counted once.
    private nonisolated static func steps(_ health: HKHealthStore, from: Date) async -> [Date: Double]? {
        await withCheckedContinuation { (c: CheckedContinuation<[Date: Double]?, Never>) in
            let these = HKQuery.predicateForSamples(withStart: from, end: nil, options: [])
            let q = HKStatisticsCollectionQuery(quantityType: HKQuantityType(.stepCount), quantitySamplePredicate: these, options: .cumulativeSum,
                                                anchorDate: from, intervalComponents: DateComponents(day: 1))
            q.initialResultsHandler = { _, found, _ in
                guard let found else { c.resume(returning: nil); return }
                var out: [Date: Double] = [:]
                for s in found.statistics() { if let n = s.sumQuantity() { out[s.startDate] = n.doubleValue(for: .count()) } }
                c.resume(returning: out)
            }
            health.execute(q)
        }
    }

    // MARK: beside an entry

    /// What's noted about an entry, and what Health has for its day where the entry says nothing itself.
    func noted(_ e: JournalEntry) -> [JournalEntry.Noted] {
        let own = e.noted
        return own + days.figures(JournalCounts.day(e.at)).filter { f in !own.contains { $0.name == f.name } }.map { JournalEntry.Noted(name: $0.name, value: $0.value) }
    }

    /// "7.2 h sleep, 8,400 steps", for a day by its start. For the page, and for a private model only.
    func line(_ day: Date) -> String? { days.line(day) }
}
