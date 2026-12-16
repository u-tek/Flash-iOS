/*
 * ZimText.swift — turn an article's HTML into compact plain text, and pick the passages
 * that best match a question, so a small on-device model only reads what it needs.
 */

import Foundation

public enum ZimText {
    /// Readable text from an article: headings, paragraphs, list items and table rows,
    /// without scripts, styles, reference markers or edit links.
    public static func plainText(html: String, maxCharacters: Int = 20_000) -> String {
        var s = html
        // drop whole elements whose content is never prose
        for tag in ["script", "style", "noscript", "svg", "math", "head"] {
            s = replace(s, "<\(tag)\\b[^>]*>[\\s\\S]*?</\(tag)\\s*>", "")
        }
        s = replace(s, "<!--[\\s\\S]*?-->", "")
        s = replace(s, "<sup\\b[^>]*class=\"[^\"]*(reference|noprint)[^\"]*\"[^>]*>[\\s\\S]*?</sup>", "")
        s = replace(s, "<span\\b[^>]*class=\"[^\"]*mw-editsection[^\"]*\"[^>]*>[\\s\\S]*?</span>", "")
        // structure
        s = replace(s, "<h([1-6])\\b[^>]*>", "\n\n## ")
        s = replace(s, "</h[1-6]\\s*>", "\n\n")
        s = replace(s, "<li\\b[^>]*>", "\n• ")
        s = replace(s, "<br\\s*/?>", "\n")
        s = replace(s, "</(p|ul|ol|dl|table|blockquote|figure|section|details)\\s*>", "\n\n")
        s = replace(s, "</(div|dd|dt|figcaption|caption|tr|summary)\\s*>", "\n")
        s = replace(s, "</t[dh]\\s*>", " | ")
        s = replace(s, "<[^>]+>", "")
        s = decodeEntities(s)
        // tidy whitespace line by line
        var lines: [String] = []
        var blank = 0
        var heading = false     // a "##" whose text landed on the next line
        for raw in s.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = raw.replacingOccurrences(of: "\u{00a0}", with: " ")
            line = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" }).joined(separator: " ")
            while line.hasSuffix(" |") { line.removeLast(2) }
            if line.hasPrefix("| ") { line.removeFirst(2) }
            if line == "##" { heading = true; continue }
            if heading, !line.isEmpty, line != "•", line != "|" {
                line = "## " + line
                heading = false
            }
            if line.isEmpty || line == "•" || line == "|" {
                blank += 1
                if blank == 1, !lines.isEmpty { lines.append("") }
                continue
            }
            blank = 0
            lines.append(line)
        }
        var text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > maxCharacters {
            let cut = text.index(text.startIndex, offsetBy: maxCharacters)
            let head = text[..<cut]
            text = String(head[..<(head.range(of: "\n", options: .backwards)?.lowerBound ?? cut)]) + "\n…"
        }
        return text
    }

    /// Splits text into passages of about `size` characters at paragraph breaks, each
    /// tagged with the section heading it sits under.
    public static func passages(_ text: String, size: Int = 900) -> [String] {
        var out: [String] = []
        var heading = ""
        var cur = ""
        func flush() {
            let t = cur.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(heading.isEmpty ? t : "[\(heading)] " + t) }
            cur = ""
        }
        for para in text.components(separatedBy: "\n") {
            if para.hasPrefix("## ") {
                flush()
                heading = String(para.dropFirst(3))
                continue
            }
            if cur.count + para.count > size, !cur.isEmpty { flush() }
            cur += (cur.isEmpty ? "" : "\n") + para
        }
        flush()
        return out
    }

    /// The passages that share the most (rare) words with the question, best first.
    /// A simple BM25 score: good enough to pick 3-6 paragraphs out of one article.
    public static func best(_ passages: [String], for question: String, limit: Int = 4) -> [String] {
        let q = Set(words(question).filter { !stopWords.contains($0) })
        guard !q.isEmpty, !passages.isEmpty else { return Array(passages.prefix(limit)) }
        let docs = passages.map(words)
        let avg = Double(docs.map(\.count).reduce(0, +)) / Double(docs.count)
        var df: [String: Int] = [:]
        for d in docs { for w in Set(d) where q.contains(w) { df[w, default: 0] += 1 } }
        let n = Double(docs.count)
        let scored = docs.enumerated().map { (i, d) -> (Int, Double) in
            var tf: [String: Int] = [:]
            for w in d where q.contains(w) { tf[w, default: 0] += 1 }
            var score = 0.0
            for (w, f) in tf {
                let idf = log(1 + (n - Double(df[w] ?? 0) + 0.5) / (Double(df[w] ?? 0) + 0.5))
                let k = 1.2, b = 0.75
                score += idf * Double(f) * (k + 1) / (Double(f) + k * (1 - b + b * Double(d.count) / max(avg, 1)))
            }
            // the lead paragraph usually holds the definition: a small nudge
            if i == 0 { score += 0.5 }
            return (i, score)
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(limit).sorted { $0.0 < $1.0 }.map { passages[$0.0] }
    }

    static func words(_ s: String) -> [String] {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { $0.count > 1 }
    }

    public static let stopWords: Set<String> = [
        "the", "and", "for", "are", "was", "were", "what", "when", "where", "which", "who", "whom",
        "why", "how", "does", "did", "do", "is", "it", "its", "of", "on", "in", "to", "a", "an",
        "as", "at", "be", "by", "or", "that", "this", "with", "from", "about", "into", "than",
        "then", "there", "their", "they", "them", "has", "have", "had", "can", "could", "would",
        "should", "will", "not", "no", "yes", "you", "your", "me", "my", "we", "our", "us",
        "tell", "explain", "please", "much", "many", "most", "more", "some", "any",
    ]

    // MARK: - helpers

    private static func replace(_ s: String, _ pattern: String, _ with: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return s }
        return re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: with)
    }

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        let named: [String: String] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ndash": "–",
            "mdash": "—", "hellip": "…", "laquo": "«", "raquo": "»", "lsquo": "‘", "rsquo": "’",
            "ldquo": "“", "rdquo": "”", "minus": "−", "times": "×", "deg": "°", "middot": "·",
            "copy": "©", "reg": "®", "euro": "€", "pound": "£", "yen": "¥", "shy": "", "thinsp": " ",
            "ensp": " ", "emsp": " ", "zwj": "", "zwnj": "",
        ]
        var out = ""
        out.reserveCapacity(s.utf8.count)
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c == "&", let semi = s[i...].prefix(12).firstIndex(of: ";") {
                let name = String(s[s.index(after: i)..<semi])
                var rep: String?
                if name.hasPrefix("#x") || name.hasPrefix("#X") {
                    if let v = UInt32(name.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) { rep = String(Character(u)) }
                } else if name.hasPrefix("#") {
                    if let v = UInt32(name.dropFirst()), let u = Unicode.Scalar(v) { rep = String(Character(u)) }
                } else {
                    rep = named[name]
                }
                if let r = rep {
                    out += r
                    i = s.index(after: semi)
                    continue
                }
            }
            out.append(c)
            i = s.index(after: i)
        }
        return out
    }
}
