/*
 * Report.swift — finished research laid out to be read: the short answer, then each part,
 * with numbers that count up in reading order. Each number is one claim, and so one quote
 * from one page (ResearchJob's own ids jump about, and `markdown` counts pages instead).
 */

import Foundation

public struct Report: Hashable, Sendable {
    public struct Part: Hashable, Sendable, Identifiable {
        public var id: Int
        public var question: String
        public var text: String
    }

    /// The short answer, citing [1], [2]…
    public var answer: String
    public var parts: [Part]
    /// The claims behind the numbers: [1] is the first.
    public var claims: [ResearchJob.Claim]
    /// Quotes looked up on their pages, the ones that weren't there included.
    public var checked: Int
    /// Claims left out because their page didn't back them.
    public var leftOut: Int
    public var pagesRead: Int

    public init(_ job: ResearchJob) {
        var order: [Int] = []
        func number(_ text: String) -> String {
            guard let re = try? NSRegularExpression(pattern: #"\[(\d+(?:,\s*\d+)*)\]"#) else { return text }
            let ns = text as NSString
            var out = "", at = 0
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: at, length: m.range.location - at))
                for piece in ns.substring(with: m.range(at: 1)).split(separator: ",") {
                    guard let id = Int(piece.trimmingCharacters(in: .whitespaces)), job.claim(id) != nil else { continue }
                    if !order.contains(id) { order.append(id) }
                    out += "[\(order.firstIndex(of: id)! + 1)]"
                }
                at = m.range.location + m.range.length
            }
            return (out + ns.substring(from: at)).replacingOccurrences(of: #"[ \t]+([.,;:!?])"#, with: "$1", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        answer = number(job.answer ?? "")
        parts = job.topics.compactMap { t in
            guard let w = t.written, !w.isEmpty else { return nil }
            return Part(id: t.id, question: t.question, text: number(w))
        }
        claims = order.compactMap { job.claim($0) }
        checked = job.claims.count + job.rejected
        leftOut = job.rejected
        pagesRead = job.pagesRead
    }

    /// "9 pages read, 14 quotes checked"
    public var counts: String {
        "\(pagesRead) page\(pagesRead == 1 ? "" : "s") read, \(checked) quote\(checked == 1 ? "" : "s") checked"
    }

    /// The parts as one text: each starts with its point in bold, or when some don't have a
    /// short one, all of them go under their questions.
    public var body: String {
        let bold = parts.map { Self.boldPoint($0.text) }
        if !bold.contains(nil) { return bold.compactMap { $0 }.joined(separator: "\n\n") }
        return parts.map { "### \($0.question)\n\n\($0.text)" }.joined(separator: "\n\n")
    }

    /// "**The rest waits in storage.**[2] More…", or nil when it doesn't start with a short
    /// sentence, or has nothing after it.
    static func boldPoint(_ text: String, longest: Int = 80) -> String? {
        guard let c = text.first, !"#-*+>|`".contains(c), let end = AnswerShape.sentenceEnds(text[...]).first, end < text.endIndex else { return nil }
        var first = String(text[..<end]), marks = ""
        while let r = first.range(of: #"\s*\[\d+\]\s*$"#, options: .regularExpression) {
            marks = first[r].trimmingCharacters(in: .whitespaces) + marks
            first.removeSubrange(r)
        }
        guard !first.isEmpty, first.count <= longest, !first.contains("["), !first.contains("\n") else { return nil }
        return "**\(first)**\(marks)\(text[end...])"
    }

    /// "Left out 2 claims. Their quotes weren’t on the pages."
    public var omissions: String? {
        switch leftOut {
        case 0: return nil
        case 1: return "Left out 1 claim. Its quote wasn’t on the page."
        default: return "Left out \(leftOut) claims. Their quotes weren’t on the pages."
        }
    }
}

extension NightPlan {
    /// "2 h 58 min", "58 min", "4 h".
    public static func length(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "a long time" }
        let m = max(1, Int((seconds / 60).rounded()))
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    /// When a night's work would start: now if it's late already, or 11 pm.
    public static func start(from now: Date, calendar: Calendar = .current) -> Date {
        let hour = calendar.component(.hour, from: now)
        if hour >= 23 || hour < 6 { return now }
        return calendar.date(bySettingHour: 23, minute: 0, second: 0, of: now) ?? now
    }
}
