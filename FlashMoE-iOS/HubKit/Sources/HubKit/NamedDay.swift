/*
 * NamedDay.swift — the day a sentence names, in English and German: "tomorrow", "on Friday",
 * "by the end of the week", "in zwei Wochen", "am 12.", counted from the day it was said.
 */

import Foundation

/// A sentence as its words, in small letters, each with where it stands.
struct Worded {
    let text: String
    private(set) var low: [String] = []
    private(set) var at: [Range<String.Index>] = []

    init(_ t: String) {
        text = t
        var start: String.Index?, i = t.startIndex
        func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber }
        func isMark(_ c: Character) -> Bool { c == "'" || c == "’" }
        while i < t.endIndex {
            let c = t[i], next = t.index(after: i)
            let goes = isWord(c) || start != nil && isMark(c) && next < t.endIndex && isWord(t[next])
            if goes { if start == nil { start = i } } else if let s = start { add(s..<i); start = nil }
            i = next
        }
        if let s = start { add(s..<t.endIndex) }
    }

    private mutating func add(_ r: Range<String.Index>) {
        low.append(text[r].lowercased().replacingOccurrences(of: "’", with: "'"))
        at.append(r)
    }

    var count: Int { low.count }
    func has(_ i: Int, _ words: [String]) -> Bool { i >= 0 && i + words.count <= low.count && low[i..<(i + words.count)].elementsEqual(words) }
    func first(_ words: [String], from: Int = 0) -> Int? { (from..<max(from, low.count)).first { has($0, words) } }
    /// The character right behind a word.
    func behind(_ i: Int) -> Character? { low.indices.contains(i) && at[i].upperBound < text.endIndex ? text[at[i].upperBound] : nil }
    /// Two words with only this between them.
    func joined(_ i: Int, by c: Character) -> Bool { i + 1 < count && behind(i) == c && text.index(after: at[i].upperBound) == at[i + 1].lowerBound }
}

public enum NamedDay {
    struct Found: Equatable {
        var day: Date
        /// The words that say it, with "on" or "bis" before them.
        var words: Range<Int>
    }

    /// The day a sentence names, as "2026-12-29"; nil when it names none.
    public static func day(in text: String, said: Date, calendar: Calendar = .current) -> String? {
        all(in: Worded(text), said: said, calendar).first.map { written($0.day, calendar) }
    }

    public static func written(_ d: Date, _ c: Calendar = .current) -> String {
        let p = c.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }

    public static func date(_ day: String, _ c: Calendar = .current) -> Date? {
        let p = day.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]), (1...31).contains(p[2]) else { return nil }
        return c.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    static func all(in w: Worded, said: Date, _ c: Calendar) -> [Found] {
        var out: [Found] = [], i = 0
        while i < w.count {
            guard let (day, n) = one(w, i, said, c) else { i += 1; continue }
            var from = i, to = i + n
            while from > (out.last?.words.upperBound ?? 0), lead.contains(w.low[from - 1]) { from -= 1 }
            if w.has(from - 2, ["first", "thing"]) { from -= 2 }
            while to < w.count, parts.contains(w.low[to]) { to += 1 }
            out.append(Found(day: day, words: from..<to))
            i = to
        }
        return out
    }

    private static let lead: Set<String> = ["on", "by", "until", "till", "before", "this", "next", "the", "coming", "later", "at", "over", "for", "from", "am", "bis", "vor", "zum", "diesen", "dieses", "diese", "dieser",
                                            "nächsten", "nächster", "nächste", "nächstes", "kommenden", "kommende", "kommendes", "spätestens", "der", "dem", "im", "laufe", "für", "ab", "des", "ende", "end", "of"]
    private static let parts: Set<String> = ["morning", "afternoon", "evening", "night", "noon", "lunchtime", "abend", "früh", "nachmittag", "vormittag", "mittag", "nacht"]
    private static let english = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    private static let german = ["sonntag", "montag", "dienstag", "mittwoch", "donnerstag", "freitag", "samstag"]
    private static let short: [String: Int] = ["sun": 1, "mon": 2, "tue": 3, "tues": 3, "wed": 4, "weds": 4, "thu": 5, "thur": 5, "thurs": 5, "fri": 6, "sat": 7]
    private static let months: [String: Int] = {
        var m: [String: Int] = [:]
        for (i, n) in ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"].enumerated() { m[n] = i + 1; if n.count > 4 { m[String(n.prefix(3))] = i + 1 } }
        for (i, n) in ["januar", "februar", "märz", "april", "mai", "juni", "juli", "august", "september", "oktober", "november", "dezember"].enumerated() { m[n] = i + 1 }
        m["jänner"] = 1; m["sept"] = 9; m["okt"] = 10; m["dez"] = 12
        return m
    }()
    private static let numbers: [String: Int] = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
                                                 "einem": 1, "einer": 1, "ein": 1, "eine": 1, "zwei": 2, "drei": 3, "vier": 4, "fünf": 5, "sechs": 6, "sieben": 7, "acht": 8, "neun": 9, "zehn": 10]

    /// A day that starts at this word, and how many words it takes.
    private static func one(_ w: Worded, _ i: Int, _ said: Date, _ c: Calendar) -> (Date, Int)? {
        let today = c.startOfDay(for: said), x = w.low[i], prev = i > 0 ? w.low[i - 1] : ""
        func plus(_ n: Int) -> Date { c.date(byAdding: .day, value: n, to: today) ?? today }
        let isNext = ["next", "nächsten", "nächster", "nächste", "nächstes"].contains(prev)
        // 0 on a Monday
        let since = (c.component(.weekday, from: today) + 5) % 7

        if w.has(i, ["day", "after", "tomorrow"]) { return (plus(2), 3) }
        if x == "übermorgen" { return (plus(2), 1) }
        if x == "tomorrow" { return (plus(1), 1) }
        if ["today", "tonight"].contains(x) || x == "this" && i + 1 < w.count && ["afternoon", "evening", "morning"].contains(w.low[i + 1]) { return (today, x == "this" ? 2 : 1) }
        if x == "heute" { return (today, i + 1 < w.count && w.low[i + 1] == "morgen" ? 2 : 1) }
        // "am Morgen" and "guten Morgen" are the morning
        if x == "morgen", !["am", "guten", "jeden", "diesen", "den", "der", "in", "einen"].contains(prev) { return (plus(1), 1) }

        if let d = weekday(x, prev) {
            var n = (d - c.component(.weekday, from: today) + 7) % 7
            if n == 0 { n = 7 }
            // "next Friday" on a Tuesday isn't this week's
            if isNext, since + n < 7 { n += 7 }
            return (plus(n), 1)
        }
        if x == "weekend" || x == "wochenende" {
            let n = since >= 5 ? 0 : 5 - since
            return (plus(isNext ? n + (since >= 5 ? 12 - since : 7) : n), 1)
        }
        if x == "week" || x == "woche" {
            if isNext || ["kommende", "kommenden", "coming"].contains(prev) { return (plus(7 - since), 1) }
            let ends = ["the", "der"].contains(prev) && i > 1 && ["of", "ende"].contains(w.low[i - 2]) || ["of", "this", "diese", "dieser"].contains(prev)
            return ends ? (plus(since < 4 ? 4 - since : 6 - since), 1) : nil
        }
        if x == "month" || x == "monat" || x == "monats" {
            let first = c.date(from: c.dateComponents([.year, .month], from: today)) ?? today, after = c.date(byAdding: .month, value: 1, to: first) ?? today
            if isNext || prev == "kommenden" { return (after, 1) }
            let ends = ["the", "des"].contains(prev) && i > 1 && ["of", "ende"].contains(w.low[i - 2]) || ["this", "diesen"].contains(prev)
            return ends ? (c.date(byAdding: .day, value: -1, to: after) ?? after, 1) : nil
        }
        if x == "in", i + 2 < w.count {
            var k = i + 1, n = Int(w.low[k]) ?? numbers[w.low[k]]
            if w.has(k, ["a", "couple", "of"]) { n = 2; k += 2 } else if w.has(k, ["a", "couple"]) { n = 2; k += 1 }
            if let n, n > 0, n < 400, k + 1 < w.count {
                switch w.low[k + 1] {
                case "day", "days", "tag", "tage", "tagen": return (plus(n), k + 2 - i)
                case "week", "weeks", "woche", "wochen": return (plus(7 * n), k + 2 - i)
                case "month", "months", "monat", "monaten": return (c.date(byAdding: .month, value: n, to: today) ?? today, k + 2 - i)
                case "hour", "hours", "minute", "minutes", "stunde", "stunden", "minuten": return n < 60 ? (today, k + 2 - i) : nil
                default: return nil
                }
            }
            return nil
        }
        return written(w, i, prev, today, c)
    }

    private static func weekday(_ x: String, _ prev: String) -> Int? {
        if let i = english.firstIndex(of: x) { return i + 1 }
        if x == "sonnabend" { return 7 }
        // "Freitagabend"; "freitags" is every one
        if let i = german.firstIndex(where: { x.hasPrefix($0) }) { let rest = String(x.dropFirst(german[i].count)); return rest.isEmpty || rest == "morgen" || parts.contains(rest) ? i + 1 : nil }
        return ["on", "by", "next", "this", "until", "before"].contains(prev) ? short[x] : nil
    }

    /// "12 June", "June 12th", "2026-12-29", "29.12.", "the 12th", "am 12."
    private static func written(_ w: Worded, _ i: Int, _ prev: String, _ today: Date, _ c: Calendar) -> (Date, Int)? {
        func number(_ k: Int, _ range: ClosedRange<Int>) -> Int? {
            guard w.low.indices.contains(k) else { return nil }
            var s = w.low[k]
            if s.count > 2, let end = ["st", "nd", "rd", "th"].first(where: { s.hasSuffix($0) }) { s = String(s.dropLast(end.count)) }
            return Int(s).flatMap { range.contains($0) ? $0 : nil }
        }
        func year(_ k: Int) -> Int? { number(k, 2000...2100) }
        func on(_ y: Int?, _ m: Int, _ d: Int) -> Date? {
            let now = c.component(.year, from: today)
            guard let day = c.date(from: DateComponents(year: y ?? now, month: m, day: d)), c.component(.day, from: day) == d else { return nil }
            // without a year it's the next one
            return y == nil && day < today ? c.date(from: DateComponents(year: now + 1, month: m, day: d)) : day
        }
        if let y = year(i), w.joined(i, by: "-"), let m = number(i + 1, 1...12), w.joined(i + 1, by: "-"), let d = number(i + 2, 1...31) { return on(y, m, d).map { ($0, 3) } }
        if let m = months[w.low[i]], let d = number(i + 1, 1...31) {
            let y = year(i + 2)
            return on(y, m, d).map { ($0, y == nil ? 2 : 3) }
        }
        guard let d = number(i, 1...31) else { return nil }
        let of = i + 1 < w.count && w.low[i + 1] == "of" ? 1 : 0
        if i + 1 + of < w.count, let m = months[w.low[i + 1 + of]] {
            let y = year(i + 2 + of)
            return on(y, m, d).map { ($0, (y == nil ? 2 : 3) + of) }
        }
        let isDue = ["am", "bis", "zum", "vom", "on", "by", "until"].contains(prev)
        if w.joined(i, by: "."), let m = number(i + 1, 1...12) {
            if w.joined(i + 1, by: "."), let y = year(i + 2) { return on(y, m, d).map { ($0, 3) } }
            // "3.5 km" isn't the third of May
            return isDue || w.behind(i + 1) == "." && w.at[i + 1].upperBound < w.text.index(before: w.text.endIndex) ? on(nil, m, d).map { ($0, 2) } : nil
        }
        let nth = w.low[i].last?.isLetter == true && ["the", "on"].contains(prev) || ["am", "bis", "zum", "vom"].contains(prev) && w.behind(i) == "."
        guard nth else { return nil }
        // the next day of a month with that number
        return c.nextDate(after: today.addingTimeInterval(-1), matching: DateComponents(day: d, hour: 0), matchingPolicy: .strict).map { ($0, 1) }
    }
}
