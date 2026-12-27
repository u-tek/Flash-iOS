/*
 * Moments.swift — when one of the app's few small shows is due, and how it's laid out: a model
 * that has come in, a report that's done, a companion's first picture, days in a row.
 */

import Foundation

public enum Moments {
    /// Only on a phone with something to spare: not in Low Power Mode, not when it's hot, not
    /// with Reduce Motion. `heat`: ProcessInfo.ThermalState's raw value (2 is serious).
    public static func mayPlay(saving: Bool, heat: Int, still: Bool) -> Bool { !saving && heat < 2 && !still }

    /// Today and the days before it that were written on, back to the last gap. Empty when today wasn't.
    public static func run(_ days: Set<Date>, today: Date, most: Int = 12, calendar c: Calendar = .current) -> [Date] {
        var out: [Date] = [], d = today
        while out.count < most, days.contains(d) {
            out.append(d)
            guard let before = c.date(byAdding: .day, value: -1, to: d) else { break }
            d = c.startOfDay(for: before)
        }
        return out
    }

    /// The first picture a companion ever sends. `shown`: the companions whose first one was.
    public static func isFirstPicture(of companion: UUID, sent: Int, shown: Set<String>) -> Bool {
        sent == 0 && !shown.contains(companion.uuidString)
    }

    /// It was coming down and now it's all there. (Not a finished one that was there all along.)
    public static func hasLanded(was: Bool, isDone: Bool) -> Bool { was && isDone }

    /// A mark for each page read, running from a line across the page into the sources.
    public struct Mark: Identifiable, Equatable, Sendable {
        public let id: Int
        /// where it starts, 0...1 of the width
        public let from: Double
        /// the source it runs into
        public let to: Int
        public let delay: Double
    }

    public static func marks(pages: Int, sources: Int, most: Int = 23) -> [Mark] {
        let n = min(most, max(pages, min(most, sources)))
        guard n > 0, sources > 0 else { return [] }
        return (0..<n).map { i in Mark(id: i, from: (Double(i) + 0.5) / Double(n), to: i % sources, delay: Double(i) * 0.013) }
    }

    /// How much of letter `i` of `n` is there when `part` (0...1) of them have come.
    public static func letter(_ i: Int, of n: Int, part: Double, soft: Int = 14) -> Double {
        min(1, max(0, (part * Double(n + soft) - Double(i)) / Double(soft)))
    }
}
