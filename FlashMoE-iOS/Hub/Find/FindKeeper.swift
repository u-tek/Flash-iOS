/*
 * FindKeeper.swift — keeps what the search knows up to date (FindShelf), a little at a time while
 * the app is open and nobody and nothing needs the phone: first the words of what's new, then
 * what they mean. It stops in the middle when something is asked for, and goes on from there.
 */

import HubKit
import UIKit

@MainActor
final class FindKeeper {
    static let shared = FindKeeper()

    /// The newest passages that are kept, of everything: about 20 MB.
    nonisolated private static let most = 20_000

    private var work: Task<Bool, Never>?
    private var gaveWay = Date.distantPast

    /// For as long as the app is there.
    func run() async {
        guard !UIDemo.isOn else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(15))
            await MeaningModel.shared.rest()
            await FindShelf.main.rest()
            await FindShelf.journal.rest()
            // once everything is in, a look now and then is enough
            if isFree, await round() { try? await Task.sleep(for: .seconds(60)) }
        }
    }

    /// A model is wanted: this ends, and what it took of the memory is given back.
    func giveWay() async {
        gaveWay = Date()
        work?.cancel()
        await MeaningModel.shared.rest(after: 0)
    }

    private var isFree: Bool {
        guard UIApplication.shared.applicationState == .active, -gaveWay.timeIntervalSinceNow > 20 else { return false }
        let s = HubServices.shared
        guard -s.router.lastInteraction.timeIntervalSinceNow > 20, !s.runner.isRunning, !PhoneWork.isMaking else { return false }
        guard ModelActivity.shared.phase == nil, !Tonight.shared.isRunning, !WorkAhead.shared.isBusy, !VoiceStage.shared.isOn else { return false }
        guard !RecordingNow.isOn, Dictation.shared.phase == .off else { return false }   // nobody touches the phone while they talk
        let r = RecordingStore.shared
        guard r.transcribing.isEmpty, r.writing.isEmpty, r.finding.isEmpty, TalkMaker.shared.making == nil, !PhotoIndexer.shared.running else { return false }
        return NightRules.canWorkAhead(.now)
    }

    /// true: there's nothing left to do.
    private func round() async -> Bool {
        let now = FindThing.Now()
        var entries: [JournalEntry]?
        if JournalStore.isKept, JournalStore.shared.isOpen { entries = JournalStore.shared.entries }
        let isKept = JournalStore.isKept, written = entries
        let t = Task.detached(priority: .utility) { () -> Bool in
            let all = FindThing.all(now)
            guard !Task.isCancelled else { return false }
            var done = await FindKeeper.fill(.main, all)
            if done, let written { done = await FindKeeper.fill(.journal, FindThing.entries(written)) }
            if done, !isKept { await FindShelf.journal.empty() }
            return done
        }
        work = t
        let watch = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !self.isFree else { continue }
                t.cancel()
                await MeaningModel.shared.rest(after: 0)
                return
            }
        }
        let done = await t.value
        watch.cancel()
        work = nil
        return done
    }

    // MARK: the work

    /// `things`: the newest first. false: it was cut short.
    nonisolated private static func fill(_ shelf: FindShelf, _ things: [FindThing]) async -> Bool {
        await shelf.keep(Set(things.map(\.id)))
        guard let known = await shelf.known() else { return true }
        // what took too long last time doesn't hold up the rest
        let late = await shelf.late
        let order = things.filter { !late.contains($0.id) } + things.filter { late.contains($0.id) }

        // 1. the words
        var kept = Set<String>(), passages = 0, read = 0
        for t in order {
            if Task.isCancelled { return false }
            guard passages < most else { break }
            let stamp = t.stamp
            if let k = known[t.id], k.stamp == stamp { passages += k.passages; kept.insert(t.id); continue }
            let parts = t.parts()
            guard !Task.isCancelled else { await shelf.wasLate(t.id); return false }
            let s = FindIndex.source(t.id, stamp: stamp, date: t.date, name: t.name, parts: parts, before: await shelf.source(t.id))
            await shelf.put(s)
            passages += s.rows.count
            kept.insert(t.id)
            read += 1
        }
        await shelf.keep(kept)

        // 2. what they mean
        let model = MeaningModel.shared
        if await model.isMissing, await ModelPack.onFreeNetwork() { await model.fetch() }
        guard !Task.isCancelled else { return false }
        guard let kind = await model.open(), await shelf.use(kind) else { return true }
        if await shelf.needsOrdinary {
            var v: [[Float]?] = []
            for s in Finding.ordinary { v.append(await model.vector(s)) }
            guard !Task.isCancelled, await model.isOpen else { return false }
            await shelf.putOrdinary(v)
        }
        guard let after = await shelf.known() else { return true }
        var understood = 0
        for t in things where (after[t.id]?.open ?? 0) > 0 {
            if Task.isCancelled { return false }
            guard var s = await shelf.source(t.id) else { continue }
            let texts = Dictionary(t.parts().map { ($0.spot, $0.text) }, uniquingKeysWith: { a, _ in a })
            var fresh = 0
            for i in s.open {
                if Task.isCancelled { break }
                let row = s.rows[i]
                var v: [Float]?
                if let all = texts[row.spot], let p = Finding.text(row.place, of: all), Finding.mark(p) == row.mark { v = await model.vector(p) }
                guard await model.isOpen else { break }
                FindIndex.set(v, in: &s.rows[i])
                fresh += 1
                // in no hurry: the phone stays cool
                try? await Task.sleep(for: .milliseconds(8))
            }
            if fresh > 0 { await shelf.put(s) }
            understood += fresh
            if Task.isCancelled { return false }
            guard await model.isOpen else { return false }
        }
        if read + understood > 0 {
            // how much, not what
            DiagnosticsCenter.shared.log("find: \(passages) passages, \(read) things read, \(understood) understood")
        }
        return true
    }
}
