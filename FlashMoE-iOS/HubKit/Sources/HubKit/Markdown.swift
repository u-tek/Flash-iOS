import Foundation

/// Block-level markdown for chat replies. Inline markup (bold, links, `code`) is left
/// in the text for the UI's inline renderer. Tolerates half-streamed input: an
/// unterminated code fence becomes a code block with `closed == false`.
public enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case code(language: String, code: String, closed: Bool)
    case list([ListItem])
    case quote([MarkdownBlock])
    case table(header: [String], alignments: [TableAlignment], rows: [[String]])
    case math(String)
    case rule
}

public enum TableAlignment: Equatable, Sendable { case leading, center, trailing }

public struct ListItem: Equatable, Sendable {
    public var text: String
    /// Nesting depth (0 = top level).
    public var depth: Int
    /// Number for ordered items, nil for bullets.
    public var number: Int?
    /// Task-list checkbox state, nil if not a task item.
    public var checked: Bool?
    public init(text: String, depth: Int, number: Int?, checked: Bool?) {
        self.text = text; self.depth = depth; self.number = number; self.checked = checked
    }
}

public enum Markdown {
    public static func parse(_ text: String) -> [MarkdownBlock] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var starts: [Int] = []
        return parseLines(lines, &starts)
    }

    /// Parses a reply that's still coming in: only what's near the change is read again.
    public final class Reader {
        private var text = ""
        private var blocks: [MarkdownBlock] = []
        /// where each block starts, in bytes
        private var starts: [Int] = []
        private var hadReturns = false
        /// the block with the change in it, and the ones before it that it can still be part of
        private static let open = 3

        public init() {}

        public func parse(_ new: String) -> [MarkdownBlock] {
            if new == text { return blocks }
            let returns = new.utf8.contains(13)
            let same = returns || hadReturns ? 0 : Self.common(text, new)
            let keep = max(0, (starts.lastIndex { $0 <= same } ?? 0) + 1 - Self.open)
            let from = keep > 0 ? starts[keep] : 0
            (text, hadReturns) = (new, returns)
            blocks.removeSubrange(keep...)
            starts.removeSubrange(keep...)
            read(from: from)
            return blocks
        }

        /// How many bytes both start with.
        private static func common(_ a: String, _ b: String) -> Int {
            var a = a, b = b
            return a.withUTF8 { p in
                b.withUTF8 { q in
                    let n = min(p.count, q.count)
                    var i = 0
                    while i < n, p[i] == q[i] { i += 1 }
                    return i
                }
            }
        }

        private func read(from: Int) {
            let u = text.utf8
            var tail = String(text[u.index(u.startIndex, offsetBy: from)...])
            if from == 0 { tail = tail.replacingOccurrences(of: "\r\n", with: "\n") }
            let lines = tail.components(separatedBy: "\n")
            var at: [Int] = []
            blocks += Markdown.parseLines(lines, &at)
            var line = 0, bytes = from
            for a in at {
                while line < a { bytes += lines[line].utf8.count + 1; line += 1 }
                starts.append(bytes)
            }
        }
    }

    // MARK: line classifiers

    static func indentWidth(_ s: Substring) -> Int {
        var w = 0
        for c in s { if c == " " { w += 1 } else if c == "\t" { w += 4 } else { break } }
        return w
    }

    static func fence(_ line: String) -> (marker: String, info: String)? {
        let t = line.drop(while: { $0 == " " })
        guard line.count - t.count <= 3 else { return nil }
        for ch in ["`", "~"] {
            let run = t.prefix(while: { String($0) == ch })
            if run.count >= 3 {
                let info = t.dropFirst(run.count).trimmingCharacters(in: .whitespaces)
                if ch == "`" && info.contains("`") { return nil }
                return (String(run), info)
            }
        }
        return nil
    }

    static func heading(_ line: String) -> (Int, String)? {
        let t = line.drop(while: { $0 == " " })
        guard line.count - t.count <= 3 else { return nil }
        let hashes = t.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes) else { return nil }
        let rest = t.dropFirst(hashes)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        var body = rest.trimmingCharacters(in: .whitespaces)
        while body.hasSuffix("#") { body.removeLast() }
        return (hashes, body.trimmingCharacters(in: .whitespaces))
    }

    static func isRule(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard let f = t.first, "-*_".contains(f) else { return false }
        let chars = t.filter { $0 != " " && $0 != "\t" }
        return chars.count >= 3 && chars.allSatisfy { $0 == f }
    }

    struct ListMarker { var indent: Int; var number: Int?; var content: String }

    static func listMarker(_ line: String) -> ListMarker? {
        let s = Substring(line)
        let ind = indentWidth(s)
        let t = s.drop(while: { $0 == " " || $0 == "\t" })
        if let f = t.first, "-*+".contains(f) {
            let rest = t.dropFirst()
            if rest.isEmpty { return ListMarker(indent: ind, number: nil, content: "") }
            if rest.first == " " || rest.first == "\t" {
                return ListMarker(indent: ind, number: nil, content: String(rest.drop(while: { $0 == " " || $0 == "\t" })))
            }
            return nil
        }
        let digits = t.prefix(while: { $0.isASCII && $0.isNumber })
        if !digits.isEmpty, digits.count <= 9 {
            let rest = t.dropFirst(digits.count)
            if let d = rest.first, d == "." || d == ")" {
                let after = rest.dropFirst()
                if after.isEmpty || after.first == " " || after.first == "\t" {
                    return ListMarker(indent: ind, number: Int(digits), content: String(after.drop(while: { $0 == " " || $0 == "\t" })))
                }
            }
        }
        return nil
    }

    static func tableCells(_ line: String) -> [String] {
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") && !t.hasSuffix("\\|") { t.removeLast() }
        var cells: [String] = []
        var cur = ""
        var inCode = false
        var prev: Character = " "
        for c in t {
            if c == "`" { inCode.toggle() }
            if c == "|" && !inCode && prev != "\\" { cells.append(cur); cur = "" } else { cur.append(c) }
            prev = c
        }
        cells.append(cur)
        return cells.map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\|", with: "|") }
    }

    static func tableAlignments(_ line: String) -> [TableAlignment]? {
        guard line.contains("-") else { return nil }
        let cells = tableCells(line)
        var out: [TableAlignment] = []
        for c in cells {
            let x = c.trimmingCharacters(in: .whitespaces)
            guard !x.isEmpty, x.allSatisfy({ $0 == "-" || $0 == ":" }), x.contains("-") else { return nil }
            let l = x.hasPrefix(":"), r = x.hasSuffix(":")
            out.append(l && r ? .center : (r ? .trailing : .leading))
        }
        return out
    }

    /// A drawing written into the reply without a fence around it.
    static func svg(_ lines: [String], at i: Int) -> (end: Int, closed: Bool)? {
        guard isDrawing(lines[i]) else { return nil }
        for k in i..<lines.count where lines[k].range(of: "</svg>", options: .caseInsensitive) != nil { return (k + 1, true) }
        return (lines.count, false)
    }

    private static func isDrawing(_ line: String) -> Bool {
        let t = line.drop(while: { $0 == " " })
        guard t.first == "<", line.count - t.count <= 3, t.prefix(4).lowercased() == "<svg" else { return false }
        return t.dropFirst(4).first.map { $0 == " " || $0 == ">" } ?? true
    }

    static func startsBlock(_ line: String) -> Bool {
        fence(line) != nil || isDrawing(line) || heading(line) != nil || isRule(line) || listMarker(line) != nil
            || line.trimmingCharacters(in: .whitespaces).hasPrefix(">")
            || line.trimmingCharacters(in: .whitespaces) == "$$"
    }

    // MARK: parser

    /// `starts`: gets the line each block starts at.
    static func parseLines(_ lines: [String], _ starts: inout [Int]) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = [], i = 0, start = 0
        defer { if blocks.count > starts.count { starts.append(start) } }
        while i < lines.count {
            if blocks.count > starts.count { starts.append(start) }
            start = i
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { i += 1; continue }

            if let f = fence(line) {
                i += 1
                var code: [String] = []
                var closed = false
                let openIndent = line.count - line.drop(while: { $0 == " " }).count
                while i < lines.count {
                    let l = lines[i]
                    if let c = fence(l), c.marker.first == f.marker.first, c.marker.count >= f.marker.count, c.info.isEmpty {
                        closed = true; i += 1; break
                    }
                    var cl = Substring(l)
                    var k = 0
                    while k < openIndent, cl.first == " " { cl = cl.dropFirst(); k += 1 }
                    code.append(String(cl)); i += 1
                }
                let lang = f.info.split(separator: " ").first.map(String.init) ?? ""
                blocks.append(.code(language: lang, code: code.joined(separator: "\n"), closed: closed))
                continue
            }
            if let d = svg(lines, at: i) {
                blocks.append(.code(language: "svg", code: lines[i..<d.end].joined(separator: "\n"), closed: d.closed))
                i = d.end
                continue
            }
            if trimmed == "$$" || trimmed == "\\[" {
                let close = trimmed == "$$" ? "$$" : "\\]"
                i += 1
                var body: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces) != close { body.append(lines[i]); i += 1 }
                if i < lines.count { i += 1 }
                blocks.append(.math(body.joined(separator: "\n")))
                continue
            }
            if trimmed.hasPrefix("$$") && trimmed.hasSuffix("$$") && trimmed.count > 4 {
                blocks.append(.math(String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)))
                i += 1; continue
            }
            if let h = heading(line) {
                blocks.append(.heading(level: h.0, text: h.1)); i += 1; continue
            }
            if isRule(line) {   // a thematic break wins over a list item ("* * *")
                blocks.append(.rule); i += 1; continue
            }
            if trimmed.hasPrefix(">") {
                var inner: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix(">") {
                        var s = t.dropFirst()
                        if s.first == " " { s = s.dropFirst() }
                        inner.append(String(s))
                    } else if !t.isEmpty, !inner.isEmpty, !startsBlock(lines[i]) {
                        inner.append(t)   // lazy continuation
                    } else { break }
                    i += 1
                }
                var within: [Int] = []
                blocks.append(.quote(parseLines(inner, &within)))
                continue
            }
            if listMarker(line) != nil {
                blocks.append(.list(parseList(lines, &i)))
                continue
            }
            if line.contains("|"), i + 1 < lines.count, let aligns = tableAlignments(lines[i + 1]) {
                let header = tableCells(line)
                if header.count == aligns.count || abs(header.count - aligns.count) <= 1 {
                    i += 2
                    var rows: [[String]] = []
                    while i < lines.count, lines[i].contains("|"), !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                        var r = tableCells(lines[i])
                        if r.count < header.count { r += Array(repeating: "", count: header.count - r.count) }
                        rows.append(Array(r.prefix(header.count)))
                        i += 1
                    }
                    let a = aligns.count >= header.count ? Array(aligns.prefix(header.count))
                        : aligns + Array(repeating: .leading, count: header.count - aligns.count)
                    blocks.append(.table(header: header, alignments: a, rows: rows))
                    continue
                }
            }
            // Paragraph (with setext headings)
            var para: [String] = [trimmed]
            i += 1
            var setext: Int? = nil
            while i < lines.count {
                let l = lines[i]
                let t = l.trimmingCharacters(in: .whitespaces)
                if t.isEmpty { break }
                if !t.isEmpty, t.allSatisfy({ $0 == "=" }) { setext = 1; i += 1; break }
                if t.count >= 2, t.allSatisfy({ $0 == "-" }), para.count >= 1 { setext = 2; i += 1; break }
                if startsBlock(l) { break }
                if l.contains("|"), i + 1 < lines.count, tableAlignments(lines[i + 1]) != nil { break }
                para.append(t)
                i += 1
            }
            if let lvl = setext {
                blocks.append(.heading(level: lvl, text: para.joined(separator: " ")))
            } else {
                blocks.append(.paragraph(para.joined(separator: "\n")))
            }
        }
        return blocks
    }

    static func parseList(_ lines: [String], _ i: inout Int) -> [ListItem] {
        var items: [ListItem] = []
        var indents: [Int] = []   // indent of each open depth
        while i < lines.count {
            let line = lines[i]
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty {
                // a blank line ends the list unless the next line continues it
                if i + 1 < lines.count, listMarker(lines[i + 1]) != nil || (indentWidth(Substring(lines[i + 1])) >= 2 && !items.isEmpty) {
                    i += 1; continue
                }
                break
            }
            if isRule(line) { break }
            if let m = listMarker(line) {
                // a top-level item of the other kind (bullet vs numbered) starts a new list
                if let first = items.first, m.indent <= (indents.first ?? 0), (m.number == nil) != (first.number == nil) { break }
                while let last = indents.last, m.indent < last { indents.removeLast() }
                if indents.isEmpty || m.indent > indents.last! + 1 { indents.append(m.indent) }
                else if m.indent > indents.last! { indents[indents.count - 1] = m.indent }
                var content = m.content
                var checked: Bool? = nil
                if content.hasPrefix("[ ] ") || content == "[ ]" { checked = false; content = String(content.dropFirst(3)).trimmingCharacters(in: .whitespaces) }
                else if content.lowercased().hasPrefix("[x] ") || content.lowercased() == "[x]" { checked = true; content = String(content.dropFirst(3)).trimmingCharacters(in: .whitespaces) }
                items.append(ListItem(text: content, depth: indents.count - 1, number: m.number, checked: checked))
                i += 1
                continue
            }
            // continuation of the previous item (indented or lazy), unless a new block starts
            if !items.isEmpty, indentWidth(Substring(line)) >= 2 || !startsBlock(line) {
                if fence(line) != nil || heading(line) != nil { break }
                if indentWidth(Substring(line)) == 0 && i > 0 && lines[i - 1].trimmingCharacters(in: .whitespaces).isEmpty { break }
                items[items.count - 1].text += "\n" + t
                i += 1
                continue
            }
            break
        }
        return items
    }

    /// Code blocks the app can preview as an artifact (live page, drawing or diagram).
    public static func isPreviewable(language: String) -> Bool {
        ["html", "svg", "xml-svg", "mermaid", "htm", "jsx", "tsx", "react"].contains(language.lowercased())
    }
}
