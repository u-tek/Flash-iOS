/*
 * JournalYears.swift — what was written on this day in the years before.
 */

import Foundation

public struct JournalYear: Identifiable, Equatable, Sendable {
    public let year: Int
    /// the day, at midnight
    public let day: Date
    /// as they were written, the first one first
    public let entries: [JournalEntry]
    public var id: Int { year }

    /// The years before with something on the day that `now` belongs to, the oldest first and not
    /// more than `most`. A journal's day ends at four in the morning.
    public static func before(_ now: Date = Date(), in all: [JournalEntry], most: Int = 4, calendar c: Calendar = .current) -> [JournalYear] {
        let today = c.dateComponents([.year, .month, .day], from: JournalCounts.day(now, c))
        var found: [Int: (day: Date, entries: [JournalEntry])] = [:]
        let long = 365.2425 * 86_400, near = 3.0 * 86_400
        for e in all where !e.text.isEmpty || !e.photos.isEmpty {
            // the calendar is slow: it's only asked about the days around this one
            let far = abs(now.timeIntervalSince(e.at).remainder(dividingBy: long))
            guard far < near else { continue }
            let day = JournalCounts.day(e.at, c), d = c.dateComponents([.year, .month, .day], from: day)
            guard d.month == today.month, d.day == today.day, let y = d.year, let now = today.year, y < now else { continue }
            found[y, default: (day, [])].entries.append(e)
        }
        return found.sorted { $0.key < $1.key }.suffix(most)
            .map { JournalYear(year: $0.key, day: $0.value.day, entries: $0.value.entries.sorted { $0.at < $1.at }) }
    }
}
