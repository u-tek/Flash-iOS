/*
 * ScanText.swift — names a scanned document's file and puts its pages' text into one
 * reply for the model, short enough to read.
 */

import Foundation

public enum ScanText {
    /// "Receipt from Coles.pdf"; with no usable title, "Scan 2026-12-23 16.20.pdf".
    public static func fileName(_ title: String?, date: Date = Date(), calendar: Calendar = .current) -> String {
        var t = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if t.lowercased().hasSuffix(".pdf") { t = String(t.dropLast(4)) }
        t = t.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|").union(.newlines).union(.controlCharacters)).joined(separator: " ")
            .split(separator: " ").joined(separator: " ")
        t = String(t.trimmingCharacters(in: CharacterSet(charactersIn: " .")).prefix(80)).trimmingCharacters(in: .whitespaces)
        if t.isEmpty {
            let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            t = String(format: "Scan %04d-%02d-%02d %02d.%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0)
        }
        return t + ".pdf"
    }

    /// The pages' text with a line before each page when there are several. Over `limit`
    /// characters it's cut, and the end says so.
    public static func joined(_ pages: [String], limit: Int = 30_000) -> String {
        let clean = pages.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard clean.contains(where: { !$0.isEmpty }) else { return "" }
        let text = clean.count == 1 ? clean[0]
            : clean.enumerated().map { "[Page \($0.offset + 1)]\n" + ($0.element.isEmpty ? "(no text)" : $0.element) }.joined(separator: "\n\n")
        guard text.count > limit else { return text }
        return String(text.prefix(limit)) + "\n[… cut: \(text.count - limit) more characters]"
    }

    /// Lines broken only because the paper was that wide, put back together (a translator
    /// reads a line at a time): a line that starts in the middle of a sentence joins the one before.
    public static func unwrapped(_ text: String) -> String {
        var out: [String] = []
        for line in text.components(separatedBy: "\n") {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard let before = out.last, !before.isEmpty, let first = l.first, first.isLowercase,
                  let end = before.last, !".!?:;".contains(end) else { out.append(line); continue }
            if end == "-", before.dropLast().last?.isLetter == true {
                out[out.count - 1] = String(before.dropLast()) + l   // "infor-" + "mation"
            } else {
                out[out.count - 1] = before + " " + l
            }
        }
        return out.joined(separator: "\n")
    }
}
