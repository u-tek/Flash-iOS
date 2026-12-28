/*
 * JournalHealth.swift — sleep and steps from the Health app, day by day beside the journal. It's
 * read again whenever the journal opens and can't be encoded on purpose: nothing of it is ever
 * written to a file, a backup, an export or the log.
 */

import Foundation

public struct JournalHealth: Equatable, Sendable {
    public struct Day: Equatable, Sendable {
        /// Hours asleep in the night that ended on this day.
        public var slept: Double?
        /// Hours in bed, where Health knows no more than that.
        public var inBed: Double?
        public var steps: Int?
        public init(slept: Double? = nil, inBed: Double? = nil, steps: Int? = nil) { self.slept = slept; self.inBed = inBed; self.steps = steps }
    }

    /// One stretch as Health has it. Watch and phone each write their own, and they overlap.
    public struct Stretch: Equatable, Sendable {
        public enum Kind: Sendable { case inBed, asleep, awake }
        public var from: Date, to: Date, kind: Kind
        public init(from: Date, to: Date, kind: Kind) { self.from = from; self.to = to; self.kind = kind }
    }

    /// By the start of the day.
    public private(set) var days: [Date: Day] = [:]

    public init() {}

    /// `steps`: by the start of the day.
    public init(sleep: [Stretch], steps: [Date: Double], calendar c: Calendar = .current) {
        for (day, all) in Dictionary(grouping: sleep.filter { $0.to > $0.from }, by: { Self.night($0.to, c) }) {
            func hours(_ kind: Stretch.Kind) -> Double? {
                // lying awake isn't sleep, also where another device took it for that
                let awake = kind == .asleep ? all.filter { $0.kind == .awake } : [], h = ((Self.together(all.filter { $0.kind == kind } + awake) - Self.together(awake)) / 360).rounded() / 10
                return h > 0 ? h : nil
            }
            if let h = hours(.asleep) { days[day, default: Day()].slept = h }
            else if let h = hours(.inBed) { days[day, default: Day()].inBed = h }
        }
        for (d, n) in steps where n >= 1 { days[c.startOfDay(for: d), default: Day()].steps = Int(n.rounded()) }
    }

    /// Only the days in that time.
    func during(_ time: DateInterval) -> JournalHealth {
        var out = self
        out.days = days.filter { $0.key >= time.start && $0.key < time.end }
        return out
    }

    /// The day a stretch of sleep belongs to: from six in the evening on it's the next one's.
    static func night(_ end: Date, _ c: Calendar) -> Date {
        let day = c.startOfDay(for: end)
        return c.component(.hour, from: end) >= 18 ? c.date(byAdding: .day, value: 1, to: day) ?? day : day
    }

    /// Seconds covered by at least one of them.
    static func together(_ all: [Stretch]) -> Double {
        var sum = 0.0, end = Date.distantPast
        for s in all.sorted(by: { $0.from < $1.from }) where s.to > end {
            sum += s.to.timeIntervalSince(max(s.from, end))
            end = s.to
        }
        return sum
    }

    public struct Figure: Equatable, Sendable { public var name: String, value: String }

    /// What stands next to a day's mark: "Sleep", "7.2 h" and "Steps", "8,400".
    public func figures(_ day: Date) -> [Figure] {
        guard let d = days[day] else { return [] }
        var out: [Figure] = []
        if let s = d.slept { out.append(Figure(name: "Sleep", value: "\(JournalAsk.short(s)) h")) } else if let b = d.inBed { out.append(Figure(name: "In bed", value: "\(JournalAsk.short(b)) h")) }
        if let n = d.steps { out.append(Figure(name: "Steps", value: Self.grouped(n))) }
        return out
    }

    /// The same in one line: "7.2 h sleep, 8,400 steps". Only a model on the phone or the user's computer may get it.
    public func line(_ day: Date) -> String? {
        guard let d = days[day] else { return nil }
        let bits = [d.slept.map { "\(JournalAsk.short($0)) h sleep" } ?? d.inBed.map { "\(JournalAsk.short($0)) h in bed" }, d.steps.map { "\(Self.grouped($0)) steps" }].compactMap { $0 }
        return bits.isEmpty ? nil : bits.joined(separator: ", ")
    }

    static func grouped(_ n: Int) -> String {
        var out = "", s = String(n)
        while s.count > 3 { out = "," + s.suffix(3) + out; s = String(s.dropLast(3)) }
        return s + out
    }

    /// What's charted, with the unit the journal uses for the same thing.
    var tracked: [(name: String, unit: String, days: [Date: Double])] {
        [("Sleep", "h", days.compactMapValues(\.slept)), ("In bed", "h", days.compactMapValues(\.inBed)), ("Steps", "", days.compactMapValues { $0.steps.map(Double.init) })]
    }
}

public extension JournalSeries {
    /// What the entries say, and where they say nothing about a night or a walk, what Health does.
    static func all(_ entries: [JournalEntry], health: JournalHealth, calendar c: Calendar = .current) -> [JournalSeries] {
        var out = all(entries, calendar: c)
        // Mood stays first
        var at = out.first?.name == mood ? 1 : 0
        for t in health.tracked where !t.days.isEmpty {
            // what they wrote about a day counts more than what was measured
            var days = t.days
            for e in entries.sorted(by: { $0.at < $1.at }) {
                if let n = e.numbers.last(where: { $0.name == t.name && $0.unit == t.unit }) { days[JournalCounts.day(e.at, c)] = n.value }
            }
            guard days.count >= 3 else { continue }
            if let i = out.firstIndex(where: { $0.name == t.name }) {
                out.remove(at: i)
                if i < at { at -= 1 }
            }
            out.insert(JournalSeries(name: t.name, unit: t.unit, chart: .columns, days: days.keys.sorted().map { Day(day: $0, value: days[$0] ?? 0) }), at: min(at, out.count))
            at += 1
        }
        return out
    }
}

public extension JournalMonth {
    /// The month's charts with what Health has for its days. Not in the month itself: what a model
    /// says about that is kept, and nothing from Health may be.
    func charts(health: JournalHealth, calendar c: Calendar = .current) -> [JournalSeries] {
        guard !entries.isEmpty, let time = c.dateInterval(of: .month, for: first) else { return series }
        let all = JournalSeries.all(entries, health: health.during(time), calendar: c)
        return all + series.filter { s in !all.contains { $0.name == s.name } }
    }
}
