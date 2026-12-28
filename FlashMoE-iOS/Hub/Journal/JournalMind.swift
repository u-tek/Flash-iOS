/*
 * JournalMind.swift — the model that reads the journal: what an entry says about sleep, mood and
 * the rest, what to remember of it, what to ask, and answers about all of it; it finds what was
 * written by an earlier day, and says what a month was about. Only ever a model on this phone or
 * on the user's own computer. The log gets counts, never words.
 */

import Foundation
import HubKit
import Observation

@MainActor
@Observable
final class JournalMind {
    static let shared = JournalMind()

    /// How far the reading of an entry is.
    enum Reading: Equatable { case waiting, done, failed }
    private(set) var reading: [UUID: Reading] = [:]
    /// The question about an entry, and what it wants to remember of it.
    private(set) var questions: [UUID: String] = [:]
    /// Which of the entry's sentences that question is about.
    private(set) var abouts: [UUID: Int] = [:]
    private(set) var kept: [UUID: [Remembered]] = [:]
    private(set) var worries: Set<UUID> = []

    struct Asked: Identifiable {
        let id = UUID()
        var question: String
        var text = ""
        var groups: [JournalAsk.Group] = []
        var series: JournalSeries?
        /// It's known what to look up; until then the days lie at rest.
        var isPlanned = false
        /// The entries are the answer, not a chart.
        var isFound = false
        var entries: [UUID] = []
        var isDone = false
    }
    private(set) var asked: [Asked] = []
    @ObservationIgnored private var asking: Task<Void, Never>?
    var isAsking: Bool { asked.last.map { !$0.isDone } ?? false }

    private var hub: HubServices { .shared }
    private var store: JournalStore { .shared }

    // MARK: which model

    /// Models that may read it: on this phone, or on the user's computer.
    var choices: [ModelRef] {
        let p = hub.providers
        return (PCLink.shared.ref.map { [$0] } ?? [])
            + p.localModels.filter(\.fit.runs).map { ModelRef(providerId: ProviderStore.onDeviceId, model: $0.name) }
            + (AppleIntelligence.unavailableReason == nil ? [p.appleModel].compactMap { $0 } : [])
    }

    static func isPrivate(_ ref: ModelRef) -> Bool {
        PCLink.shared.runs(ref) || ref.providerId == ProviderStore.onDeviceId || ref.providerId == ProviderStore.appleId
    }

    var model: ModelRef? {
        if let m = store.settings.model, Self.isPrivate(m), choices.contains(m) { return m }
        return PCLink.shared.phone.flatMap { Self.isPrivate($0) ? $0 : nil }
    }

    /// The same, once it's known which models are on the phone.
    func modelNow() async -> ModelRef? {
        if hub.providers.localModels.isEmpty { await hub.providers.refreshLocalModels() }
        return model
    }

    /// Asks it one thing, once the chat and the picture model are done with the phone.
    /// `hides`: what Health says in it, which the outbox doesn't keep when it goes to the PC.
    private func ask(_ prompt: String, _ system: String, _ most: Int, patient: Bool, hides: [String] = []) async -> String? {
        if hub.providers.localModels.isEmpty { await hub.providers.refreshLocalModels() }
        guard let ref = model, let r = try? ProviderFactory.make(ref, providers: hub.providers, engine: hub.engine) else { return nil }
        if patient { while hub.runner.isRunning || PhoneWork.isMaking { try? await Task.sleep(for: .seconds(1)); if Task.isCancelled { return nil } } }
        let own = AskedFrom(SentFrom(page: "Journal", isShut: true, hides: hides), r.provider)
        do { return try await OneShot(provider: own, model: ref.model).ask(prompt, system: system, maxTokens: most) }
        catch {
            if !Task.isCancelled { DiagnosticsCenter.shared.log("journal: the model didn't answer (\((error as NSError).code))") }
            return nil
        }
    }

    private func today() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEEE yyyy-MM-dd"
        return f.string(from: Date())
    }

    // MARK: reading an entry

    /// Reads an entry that was just finished, while the user answers how the day was.
    func read(_ id: UUID) {
        guard let e = store.entry(id), !UIDemo.isOn else { return }
        if JournalReading.isWorrying(e.text) { worries.insert(id) }
        guard !e.text.isEmpty else { reading[id] = .done; return }
        reading[id] = .waiting
        whenFree { [weak self] in await self?.notes(id) }
    }

    /// Goes through what was never read (the app was closed, or there was no model), and finds
    /// today's question. Quietly, and only when the phone is fit for it.
    func catchUp() {
        guard store.isOpen, !UIDemo.isOn else { return }
        let left = store.unread.filter { reading[$0] != .waiting }.suffix(5)
        let due = store.hasQuestion || store.counts.wroteToday ? nil : JournalQuestions.prompt(store.known, last: store.entries.first)
        guard !left.isEmpty || due != nil else { return }
        let s = PhoneState.now
        guard s.heat < .hot, !s.lowPower, !hub.runner.isRunning, !WorkAhead.shared.isBusy, !PhoneWork.isMaking, !Tonight.shared.isRunning else { return }
        WorkAhead.shared.start { [weak self] in
            guard let self else { return }
            if let due, let q = await self.ask(due, "Reply with the question only.", 40, patient: false).flatMap(JournalQuestions.read), !Task.isCancelled { self.store.ask(q) }
            for id in left where !Task.isCancelled { await self.notes(id) }
        }
    }

    /// As work ahead, so a chat goes first; if something else is on, right after it.
    private func whenFree(_ work: @escaping @MainActor () async -> Void) {
        Task {
            for _ in 0..<240 where WorkAhead.shared.isBusy { try? await Task.sleep(for: .milliseconds(500)) }
            WorkAhead.shared.start(work)
        }
    }

    private func notes(_ id: UUID) async {
        guard let e = store.entry(id), !e.text.isEmpty else { store.skip(id); reading[id] = .done; return }
        let start = Date()
        let prompt = JournalReading.prompt(e, today: today(), names: store.names, topics: store.topics, known: store.known)
        guard let said = await ask(prompt, "You read journal entries and note things down. Reply with the lines only.", 260, patient: true), !Task.isCancelled,
              store.entry(id)?.text == e.text else { reading[id] = .failed; return }
        let n = JournalReading.read(said, of: e, names: store.names, topics: store.topics)
        store.note(n, on: id)
        abouts[id] = n.about
        questions[id] = n.questions.first
        kept[id] = n.keep
        if n.needsCare { worries.insert(id) }
        reading[id] = .done
        DiagnosticsCenter.shared.log("journal: read an entry of \(e.words) words in \(Int(Date().timeIntervalSince(start))) s: \(n.numbers.count + n.did.count) counted, \(n.topics.count) subjects, \(n.keep.count) kept")
    }

    /// Something from the last question, to ask about tomorrow.
    func keep(_ m: [Remembered], from id: UUID) {
        store.remember(m)
        kept[id, default: []] += m
    }

    /// When no model has a question ready: one that goes with how the day was.
    static func plain(mood: Int?) -> String {
        switch mood ?? 3 {
        case 4...: "What made it good?"
        case ...2: "What made it hard?"
        default: "What would have made it better?"
        }
    }

    // MARK: asking it

    func ask(_ question: String) {
        asking?.cancel()
        if let i = asked.indices.last, !asked[i].isDone { asked.remove(at: i) }
        asked.append(Asked(question: question))
        let id = asked[asked.count - 1].id
        asking = Task { [weak self] in await self?.answer(question, id) }
    }

    func stop() {
        asking?.cancel()
        if let i = asked.indices.last, !asked[i].isDone { asked.remove(at: i) }
    }

    func clear() { asking?.cancel(); asked = [] }

    private func change(_ id: UUID, _ f: (inout Asked) -> Void) {
        guard let i = asked.firstIndex(where: { $0.id == id }) else { return }
        f(&asked[i])
    }

    private func answer(_ question: String, _ id: UUID) async {
        let all = store.entries, names = store.series.map(\.name), topics = store.topics
        guard !all.isEmpty else { change(id) { $0.text = "There are no entries yet."; $0.isDone = true }; return }
        let plan = JournalAsk.plan(await ask(JournalAsk.prompt(question, names: names, topics: topics), "Reply with one line.", 40, patient: true) ?? "",
                                   question: question, names: names, topics: topics)
        guard !Task.isCancelled else { return }
        change(id) { $0.isPlanned = true }
        var figures = "", spoken = "", from: [JournalEntry] = []
        switch plan {
        case .compare(let what, let by):
            guard let s = store.series.first(where: { $0.name == what }) else { break }
            if let g = JournalAsk.compare(what, by: by, in: all, health: HealthDays.shared.days) {
                let lines = g.map { "\($0.label): \(value($0.average, s)) on average over \($0.days) days" }
                figures = "\(what), by \(by). " + lines.joined(separator: ". ")
                spoken = "\(what): \(value(g[0].average, s)) (\(g[0].label.lowercased())), \(value(g[1].average, s)) (\(g[1].label.lowercased()))."
                // every day first, then they part
                change(id) { $0.series = s }
                try? await Task.sleep(for: .seconds(0.9))
                guard !Task.isCancelled else { return }
                change(id) { $0.groups = g }
            } else {
                spoken = "There aren't enough days yet to compare \(what.lowercased()) and \(by.lowercased())."
                change(id) { $0.text = spoken; $0.isDone = true }
                return
            }
            from = all.filter { e in e.topics.contains(by) || e.did.contains(by) || e.numbers.contains { $0.name == by } }
        case .over(let name, let days):
            guard var s = store.series.first(where: { $0.name == name }) else { break }
            let since = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? .distantPast
            s.days = s.days.filter { $0.day >= since }
            let done = s.days.filter { $0.value > 0 }.count
            let sum = JournalAsk.short(s.days.reduce(0) { $0 + $1.value })
            figures = s.chart == .dots ? "\(name): on \(done) days in the last \(days)"
                : "\(name) in the last \(days) days: \(value(s.average, s)) on average over \(s.days.count) days" + (name == JournalSeries.mood ? "" : ", \(sum)\(s.unit.isEmpty ? "" : " \(s.unit)") in all")
            spoken = figures + "."
            change(id) { $0.series = s }
            from = all.filter { e in e.at >= since && (name == JournalSeries.mood ? e.mood != nil : e.did.contains(name) || e.numbers.contains { $0.name == name }) }
        case .find(let words):
            from = JournalAsk.fitting(all, to: words == question ? question : question + " " + words)
            change(id) { $0.isFound = true }
        }
        let read = from.isEmpty ? JournalAsk.fitting(all, to: question) : Array(from.prefix(6))
        change(id) { $0.entries = read.map(\.id) }
        let prompt = JournalAsk.answering(question, figures: figures, entries: read, known: Remembering.fitting(store.known, to: question, today: Date(), most: 8)) {
            $0.formatted(.dateTime.weekday(.wide).day().month(.wide).year()) + (HealthDays.shared.line(JournalCounts.day($0)).map { " (\($0))" } ?? "")
        }
        let health = HealthDays.shared.days.days.isEmpty ? [] : read.compactMap { HealthDays.shared.line(JournalCounts.day($0.at)) } + [figures]
        let said = await ask(prompt, "You answer from the journal.", 120, patient: true, hides: health)
        guard !Task.isCancelled else { return }
        change(id) { a in
            a.text = said ?? (spoken.isEmpty ? model == nil ? "Download a model to ask your journal." : "That didn't work. Ask again." : spoken)
            a.isDone = true
        }
    }

    private func value(_ v: Double, _ s: JournalSeries) -> String {
        s.name == JournalSeries.mood ? "\(JournalAsk.short((v * 10).rounded() / 10)) of 5" : s.shown(v)
    }

    // MARK: an earlier you

    /// A question to the journal as it was on a day, and the sentences in it that answer.
    struct Earlier: Identifiable {
        let id = UUID()
        let question: String, day: Date
        var lines: [JournalEarlier.Line] = []
        var isDone = false
    }
    private(set) var earlier: [Earlier] = []
    /// The day that's asked about; nil: a year ago, or as far back as the journal goes.
    var earlierDay: Date?
    @ObservationIgnored private var recalling: Task<Void, Never>?
    var isRecalling: Bool { earlier.last.map { !$0.isDone } ?? false }

    func recall(_ question: String, upTo day: Date) {
        stopRecalling()
        let new = Earlier(question: question, day: day)
        earlier.append(new)
        recalling = Task { [weak self] in await self?.recalled(new) }
    }

    func stopRecalling() {
        recalling?.cancel()
        earlier.removeAll { !$0.isDone }
    }

    /// The model only points at sentences; which ones are really there is for JournalEarlier to say.
    private func recalled(_ new: Earlier) async {
        let start = Date()
        let found = await JournalEarlier.answer(new.question, upTo: new.day, in: store.entries,
                                                date: { $0.formatted(.dateTime.weekday(.wide).day().month(.wide).year()) },
                                                ask: { prompt, most in await self.ask(prompt, "You look things up in a journal. Reply with one line.", most, patient: true) })
        guard !Task.isCancelled, let i = earlier.firstIndex(where: { $0.id == new.id }) else { return }
        earlier[i].lines = found.lines
        earlier[i].isDone = true
        DiagnosticsCenter.shared.log("journal: \(found.lines.count) sentences from an earlier day in \(Int(Date().timeIntervalSince(start))) s, \(found.thrown) thrown out\(found.byWords ? ", by their words" : "")")
    }

    // MARK: a month

    /// The month that's being put into words.
    private(set) var telling: String?
    /// The ones a model had nothing to say about that can be used.
    @ObservationIgnored private var untold: Set<String> = []

    /// A few words about a month, once for what's written in it. Without a model here there are none.
    func tell(_ m: JournalMonth, made: [String]) async {
        guard !UIDemo.isOn, m.isWorthTelling, store.words(about: m) == nil, !untold.contains(m.key + m.stamp) else { return }
        if hub.providers.localModels.isEmpty { await hub.providers.refreshLocalModels() }
        let s = PhoneState.now
        guard model != nil, s.heat < .hot, !s.lowPower else { return }
        // as work ahead, so a chat goes first
        while WorkAhead.shared.isBusy || hub.runner.isRunning || PhoneWork.isMaking || Tonight.shared.isRunning {
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled { return }
        }
        // the page was left and opened again while it was being written
        guard !Task.isCancelled, store.words(about: m) == nil, !untold.contains(m.key + m.stamp) else { return }
        telling = m.key
        WorkAhead.shared.start { [weak self] in await self?.tells(m, made) }
    }

    private func tells(_ m: JournalMonth, _ made: [String]) async {
        defer { telling = nil }
        let start = Date()
        let day: (Date) -> String = { JournalCounts.day($0).formatted(.dateTime.weekday(.wide).day().month(.wide)) }
        guard let said = await ask(m.prompt(made: made, date: day), "You say in a few plain words what a month was about.", 160, patient: true), !Task.isCancelled else { return }
        let words = m.read(said, made: made, date: day)
        if let words { store.keep(words, about: m) } else { untold.insert(m.key + m.stamp) }
        DiagnosticsCenter.shared.log("journal: a month of \(m.entries.count) entries in words in \(Int(Date().timeIntervalSince(start))) s\(words == nil ? ", not used" : "")")
    }

    // MARK: companions

    /// What a companion may know from it, when that's switched on.
    func forCompanions(_ about: String) -> [Remembered] {
        guard store.isOpen, store.settings.companions else { return [] }
        var out = Remembering.fitting(store.known, to: about, today: Date(), most: 5)
        if let e = store.entries.first, Date().timeIntervalSince(e.at) < 3 * 86_400, !JournalReading.isWorrying(e.text) {
            out.append(Remembered(text: "From their journal, \(e.at.formatted(.dateTime.weekday(.wide))): \(e.text.prefix(240))", day: nil))
        }
        return out
    }

    // MARK: screenshots

    func demo(_ id: UUID, question: String, kept k: [Remembered], asked a: [Asked] = []) {
        reading[id] = .done; questions[id] = question; kept[id] = k; asked = a
        abouts[id] = JournalStore.shared.entry(id).flatMap { JournalText.about(question, in: $0.text) }
    }

    func demo(earlier e: [Earlier]) { earlier = e; earlierDay = e.last?.day }
}

extension JournalSeries {
    /// "7.1 h", "Good", "3".
    func shown(_ v: Double) -> String {
        if name == JournalMonth.wordsName { return "\(Int(v.rounded()))" }
        if name == Self.mood { return JournalEntry.moods[min(4, max(0, Int(v.rounded()) - 1))] }
        return JournalAsk.short((v * 10).rounded() / 10) + (unit.isEmpty ? "" : " \(unit)")
    }
}
