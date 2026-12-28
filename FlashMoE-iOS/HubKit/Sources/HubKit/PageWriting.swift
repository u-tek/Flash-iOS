/*
 * PageWriting.swift — the code of a page in what a model writes: whole files in fenced
 * blocks, SEARCH/REPLACE changes, a file that stops halfway and goes on in the next reply,
 * and a tool call cut off by the length limit.
 */

import Foundation

public enum PageWriting {
    /// What a reply is made of: words, and code for the page.
    public enum Piece: Equatable, Sendable {
        case words(String)
        /// A whole file. `closed`: its block has ended.
        case file(name: String?, language: String, code: String, closed: Bool)
        case change(search: String, replace: String, closed: Bool)

        public var isCode: Bool { if case .words = self { return false }; return true }
        /// A file or a change that's written to its end.
        public var isFinished: Bool {
            switch self {
            case .words: return false
            case .file(_, _, _, let closed), .change(_, _, let closed): return closed
            }
        }
    }

    // MARK: Reading a reply

    /// The reply in order. Code that isn't for a page (a shell command, a snippet that
    /// explains something) stays with the words. `changing`: there's a page already, so even
    /// a lone CSS or JavaScript file is one of its files when it says so.
    public static func pieces(_ text: String, changing: Bool = false) -> [Piece] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let page = changing || text.range(of: "<!doctype html", options: .caseInsensitive) != nil || text.range(of: "<html", options: .caseInsensitive) != nil
        var out: [Piece] = []
        var words: [String] = []
        func flush() {
            let t = words.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(.words(t)) }
            words = []
        }
        var i = 0
        while i < lines.count {
            if marker(lines[i], "<") {
                // <<<<<<< SEARCH … ======= … >>>>>>> REPLACE, inside a fence or not
                var search: [String] = [], replace: [String] = [], half = 0, k = i + 1
                while k < lines.count {
                    if half == 0, marker(lines[k], "=") { half = 1 }
                    else if marker(lines[k], ">") { half = 2; break }
                    else if half == 0 { search.append(lines[k]) } else { replace.append(lines[k]) }
                    k += 1
                }
                if let last = words.last, isFence(last) || isFileName(last) { words.removeLast() }
                if let last = words.last, isFence(last) || isFileName(last) { words.removeLast() }
                flush()
                out.append(.change(search: search.joined(separator: "\n"), replace: replace.joined(separator: "\n"), closed: half == 2))
                i = k + 1
                if i < lines.count, lines[i].trimmingCharacters(in: .whitespaces) == "```" { i += 1 }
                continue
            }
            if let f = Markdown.fence(lines[i]) {
                var code: [String] = [], k = i + 1, closed = false, change = false
                while k < lines.count {
                    if let c = Markdown.fence(lines[k]), c.marker.first == f.marker.first, c.marker.count >= f.marker.count, c.info.isEmpty { closed = true; break }
                    if marker(lines[k], "<") { change = true; break }
                    code.append(lines[k])
                    k += 1
                }
                if change { words.append(lines[i]); i += 1; continue }   // the block holds changes
                // a block can start with its file's name on a line of its own, bare or as a comment
                var inside: String?
                if let at = code.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                    let bare = isFileName(code[at])
                    if bare || isNameComment(code[at]) { inside = Self.name(in: code[at]) }
                    if bare { code.removeSubrange(...at) }
                }
                let body = code.joined(separator: "\n")
                let language = String(f.info.prefix { $0.isLetter || $0.isNumber || $0 == "-" }).lowercased()
                let name = Self.name(in: f.info) ?? inside ?? words.last.flatMap { isFileName($0) ? Self.name(in: $0) : nil }
                if isPage(body, language, name: name, page: page) {
                    if let last = words.last, isFileName(last) { words.removeLast() }
                    flush()
                    out.append(.file(name: name, language: language, code: body, closed: closed))
                } else {
                    words += lines[i..<min(k + 1, lines.count)]
                }
                i = k + 1
                continue
            }
            // the whole page with no fence around it, as models made for web pages write it
            if lines[i].range(of: #"^\s*<!doctype html"#, options: [.regularExpression, .caseInsensitive]) != nil {
                let end = lines[i...].firstIndex { $0.range(of: "</html>", options: .caseInsensitive) != nil }
                flush()
                out.append(.file(name: "index.html", language: "html", code: lines[i...(end ?? lines.count - 1)].joined(separator: "\n"), closed: end != nil))
                i = (end ?? lines.count - 1) + 1
                continue
            }
            words.append(lines[i])
            i += 1
        }
        flush()
        return out
    }

    /// Whether a block of code is a page, or part of one: not a snippet that explains a tag.
    /// `page`: there's a page these could belong to.
    static func isPage(_ code: String, _ language: String, name: String?, page: Bool) -> Bool {
        let c = code.prefix(4000).lowercased()
        switch language {
        case "html", "htm", "xhtml", "":
            if c.contains("<!doctype html") || c.contains("<html") || (page && name != nil) { return true }
            return language.isEmpty ? false : code.count > 300 && (c.contains("<body") || code.range(of: "<style", options: .caseInsensitive) != nil || code.range(of: "<script", options: .caseInsensitive) != nil)
        case "jsx", "tsx", "react":
            return code.count > 200 && code.contains("export default")
        case "css", "js", "javascript", "mjs", "svg":
            return page && (name != nil || code.count > 200)
        default:
            return false
        }
    }

    private static func marker(_ line: String, _ c: Character) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        let n = t.prefix { $0 == c }.count
        guard (5...9).contains(n) else { return false }
        let rest = t.dropFirst(n).trimmingCharacters(in: .whitespaces).uppercased()
        switch c {
        case "<": return rest.hasPrefix("SEARCH") || rest.hasPrefix("ORIGINAL") || rest.hasPrefix("HEAD")
        case ">": return rest.isEmpty || rest.hasPrefix("REPLACE") || rest.hasPrefix("UPDATED")
        default: return rest.isEmpty
        }
    }

    private static func isFence(_ line: String) -> Bool { Markdown.fence(line) != nil }

    /// A line that only names a file: "**style.css**", "### index.html", "`app.js`:".
    private static func isFileName(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t*#`:"))
        return !t.contains(" ") && name(in: t) == t
    }

    /// "<!-- index.html -->", "/* style.css */", "// app.js"
    private static func isNameComment(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard ["<!--", "/*", "//"].contains(where: t.hasPrefix) else { return false }
        return isFileName(t.trimmingCharacters(in: CharacterSet(charactersIn: " <!->/*")))
    }

    /// The file named in a fence's info string ("html index.html", "html:src/index.html", "css title=style.css").
    private static func name(in s: String) -> String? {
        for part in s.split(whereSeparator: { " \t:=\"'`*#(){},".contains($0) }) {
            guard let dot = part.lastIndex(of: "."), dot != part.startIndex else { continue }
            let ext = part[part.index(after: dot)...].lowercased()
            if ["html", "htm", "css", "js", "jsx", "tsx", "mjs"].contains(ext), part.allSatisfy({ $0.isLetter || $0.isNumber || "-_./".contains($0) }) { return String(part) }
        }
        return nil
    }

    // MARK: Files

    /// The files whole blocks stand for, by name: the page is index.html (App.jsx when it's a
    /// React component); a stylesheet or script without a name gets the one the page links,
    /// and one the page forgot to link is linked.
    public static func files(_ pieces: [Piece], having old: [String: String] = [:]) -> [(name: String, code: String)] {
        var out: [(name: String, code: String)] = []
        func put(_ name: String, _ code: String) {
            if let i = out.firstIndex(where: { $0.name == name }) { out[i].code = code } else { out.append((name, code)) }
        }
        var loose: [(ext: String, code: String)] = []
        for case .file(let named, let language, let code, _) in pieces {
            let name = named.map(plain)
            switch language {
            case "jsx", "react": put(name ?? "App.jsx", code)
            case "tsx": put(name ?? "App.tsx", code)
            case "css": if let name { put(name, code) } else { loose.append(("css", code)) }
            case "js", "javascript", "mjs": if let name { put(name, code) } else { loose.append(("js", code)) }
            case "svg": if let name { put(name, code) }
            default: put(name ?? "index.html", code)
            }
        }
        func linked(_ ext: String) -> [String] {
            var names = Set(old.keys).union(out.map(\.name))
            names = names.filter { n in out.contains { $0.name == n } }
            return out.filter { $0.name.hasSuffix(".html") }.flatMap { missing($0.code, having: names) }.filter { $0.hasSuffix("." + ext) }
        }
        for l in loose { put(linked(l.ext).first ?? (l.ext == "css" ? "style.css" : "app.js"), l.code) }

        if let i = out.firstIndex(where: { $0.name == "index.html" }) {
            for f in out where f.name.hasSuffix(".css") || f.name.hasSuffix(".js") {
                let short = f.name.split(separator: "/").last.map(String.init) ?? f.name
                guard !out.contains(where: { $0.name != f.name && $0.code.contains(short) }) else { continue }
                let css = f.name.hasSuffix(".css")
                let tag = css ? "<link rel=\"stylesheet\" href=\"\(f.name)\">" : "<script src=\"\(f.name)\"></script>"
                if let r = out[i].code.range(of: css ? "</head>" : "</body>", options: [.caseInsensitive, .backwards]) {
                    out[i].code.insert(contentsOf: tag + "\n", at: r.lowerBound)
                } else { out[i].code += "\n" + tag }
            }
        }
        return out
    }

    /// "./src/../style.css" → "style.css": a path inside the site's own folder.
    public static func plain(_ path: String) -> String {
        var parts: [Substring] = []
        for p in path.split(separator: "/") where p != "." { if p == ".." { _ = parts.popLast() } else { parts.append(p) } }
        return parts.joined(separator: "/")
    }

    /// A site's files with the changes made: what's new, and the changes whose place wasn't found.
    public static func applying(_ pieces: [Piece], to files: [String: String]) -> (files: [String: String], missed: [String]) {
        var now = files
        for f in Self.files(pieces, having: files) { now[f.name] = f.code }
        var missed: [String] = []
        for case .change(let search, let replace, true) in pieces {
            let order = now.keys.sorted { ($0 == "index.html" ? "" : $0) < ($1 == "index.html" ? "" : $1) }
            // the file that has it letter by letter first, then one that nearly does
            if let f = order.first(where: { now[$0]!.contains(search) }) ?? order.first(where: { replacing(search, with: replace, in: now[$0]!) != nil }),
               let s = replacing(search, with: replace, in: now[f]!) { now[f] = s }
            else { missed.append(search) }
        }
        return (now, missed)
    }

    /// The page's own name: its title, or its first big heading.
    public static func title(_ html: String) -> String? {
        for tag in ["title", "h1"] {
            guard let open = html.range(of: "<\(tag)(\\s[^>]*)?>", options: [.regularExpression, .caseInsensitive]),
                  let close = html.range(of: "</\(tag)>", options: .caseInsensitive, range: open.upperBound..<html.endIndex) else { continue }
            var t = html[open.upperBound..<close.lowerBound].replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
            for (a, b) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " "), ("&mdash;", "—"), ("&ndash;", "–"), ("&middot;", "·")] {
                t = t.replacingOccurrences(of: a, with: b)
            }
            t = t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            // "Crumb & Co. | Fresh bread in Leeds": the name comes first
            for sep in [" | ", " — ", " – ", " - ", " · ", ": "] { if let r = t.range(of: sep), r.lowerBound > t.startIndex { t = String(t[..<r.lowerBound]) } }
            if !t.isEmpty { return String(t.prefix(60)) }
        }
        return nil
    }

    // MARK: Changes

    /// Replaces `search` with `new`. When it isn't there letter by letter, the lines are
    /// compared without their spacing, and one or two in ten may differ in a long passage.
    /// Nil: not found.
    public static func replacing(_ search: String, with new: String, in text: String) -> String? {
        let s = trimmingBlankLines(search)
        guard !s.isEmpty else { return nil }
        if let r = text.range(of: s) { return text.replacingCharacters(in: r, with: trimmingBlankLines(new)) }

        let have = text.components(separatedBy: "\n"), want = s.components(separatedBy: "\n").map(key)
        guard want.count <= have.count else { return nil }
        let keys = have.map(key)
        var best = (at: -1, hits: 0), ties = 0
        for at in 0...(have.count - want.count) {
            var hits = 0
            for k in want.indices where keys[at + k] == want[k] { hits += 1 }
            if hits > best.hits { best = (at, hits); ties = 0 } else if hits == best.hits { ties += 1 }
        }
        let misses = want.count - best.hits
        guard best.at >= 0, misses == 0 || (want.count >= 5 && misses * 6 <= want.count && ties == 0) else { return nil }

        // the new lines keep the page's own indentation
        let old = have[best.at].prefix { $0 == " " || $0 == "\t" }, had = s.prefix { $0 == " " || $0 == "\t" }
        var lines = trimmingBlankLines(new).components(separatedBy: "\n")
        if old.count > had.count {
            let more = String(repeating: old.first == "\t" ? "\t" : " ", count: old.count - had.count)
            lines = lines.map { $0.isEmpty ? $0 : more + $0 }
        }
        if new.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lines = [] }
        return (Array(have[..<best.at]) + lines + Array(have[(best.at + want.count)...])).joined(separator: "\n")
    }

    /// The place in `text` that looks most like `search`, for a model that has to try again.
    public static func closest(to search: String, in text: String) -> String? {
        let have = text.components(separatedBy: "\n"), keys = have.map(key)
        let want = search.components(separatedBy: "\n").map(key).filter { $0.count > 3 }
        guard !want.isEmpty else { return nil }
        func words(_ s: String) -> Set<String> { Set(s.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)) }
        let sought = words(want.joined(separator: " "))
        guard !sought.isEmpty else { return nil }
        let n = min(max(want.count, 3), 12)
        var best = (at: 0, score: 0.0)
        for at in stride(from: 0, to: max(1, have.count - n + 1), by: 1) {
            let there = words(keys[at..<min(at + n, keys.count)].joined(separator: " "))
            let score = Double(there.intersection(sought).count) / Double(max(there.count, sought.count))
            if score > best.score { best = (at, score) }
        }
        guard best.score > 0.3 else { return nil }
        return have[best.at..<min(best.at + n, have.count)].joined(separator: "\n")
    }

    private static func key(_ line: String) -> String { line.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    private static func trimmingBlankLines(_ s: String) -> String {
        var l = s.components(separatedBy: "\n")
        while let f = l.first, f.allSatisfy(\.isWhitespace), l.count > 1 { l.removeFirst() }
        while let e = l.last, e.allSatisfy(\.isWhitespace), l.count > 1 { l.removeLast() }
        return l.joined(separator: "\n")
    }

    // MARK: Going on after a cut

    /// Code that stops halfway: the reply's last block never closed.
    public static func isCut(_ text: String) -> Bool {
        switch pieces(text, changing: true).last {
        case .file(_, _, _, false)?, .change(_, _, false)?: return true
        default: return false
        }
    }

    /// What a model is told when its reply was cut off inside a file.
    public static func goOn(_ text: String) -> String {
        let end = text.suffix(160)
        return "Your reply hit its length limit in the middle of the code. Go on from exactly where it stopped, with nothing before the code: "
            + "no new ``` line, no explanation, and don't repeat anything. The last thing you wrote was:\n\(end)"
    }

    /// The reply with its continuation: without the ``` a model starts again with, and
    /// without what it says a second time.
    public static func joined(_ first: String, _ more: String) -> String {
        var next = more
        // a preface and a new fence before the code goes on
        let head = next.prefix(400)
        if let f = head.range(of: "```") {
            let before = head[..<f.lowerBound]
            // one with a language: a bare ``` is where the code ends
            if before.count < 200, !before.contains(where: { "<>{};".contains($0) }), next[f.upperBound...].first?.isLetter == true,
               let nl = next[f.upperBound...].firstIndex(of: "\n") {
                next = String(next[next.index(after: nl)...])
            }
        }
        // it started the whole page over
        let start = next.drop { $0.isWhitespace }.prefix(15).lowercased()
        if start.hasPrefix("<!doctype html") || start.hasPrefix("<html"), let open = first.range(of: "```", options: .backwards), let nl = first[open.upperBound...].firstIndex(of: "\n") {
            return String(first[...nl]) + next
        }
        let a = Array(first.suffix(800)), b = Array(next.prefix(800))
        var k = min(a.count, b.count)
        while k >= 8 {
            if a.suffix(k).elementsEqual(b.prefix(k)) { return first + String(next.dropFirst(k)) }
            k -= 1
        }
        // it wrote the line it was in again, from the start
        let line = first.components(separatedBy: "\n").last ?? "", said = line.trimmingCharacters(in: .whitespaces)
        let again = next.drop { $0 == "\n" }
        if said.count >= 3, again.drop(while: { $0 == " " || $0 == "\t" }).hasPrefix(said) { return String(first.dropLast(line.count)) + again }
        return first + next
    }

    // MARK: What needs no asking

    /// A site's files with the slips put right that small models keep making and that have one
    /// answer: "//" comments in a stylesheet, which take the next rule down with them; a screen
    /// with the class hidden that another rule shows again; a canvas or photo wider than a phone;
    /// a game with arrow keys only.
    public static func mended(_ files: [String: String]) -> [String: String] {
        var files = swiped(files)
        for (f, code) in files where f.hasSuffix(".css") { files[f] = styleComments(code) }
        for (f, code) in files where f.hasSuffix(".html") {
            for m in code.matches(of: #/(?is)<style\b[^>]*>(.*?)<\/style>/#).reversed() { files[f]!.replaceSubrange(m.1.startIndex..<m.1.endIndex, with: styleComments(String(m.1))) }
        }
        let html = files.filter { $0.key.hasSuffix(".html") }.sorted { $0.key < $1.key }.map(\.value).joined(separator: "\n")
        let js = files.filter { $0.key.hasSuffix(".js") }.sorted { $0.key < $1.key }.map(\.value).joined(separator: "\n") + "\n" + html
        // its styles: a file, or the first block in the page; someone else's are left alone
        guard !html.contains(#/(?i)<(?:link|script)\b[^>]*\bhttps?:\/\/(?!fonts\.)/#) else { return files }
        let sheet = files.keys.filter { $0.hasSuffix(".css") }.sorted().first ?? "index.html"
        guard let whole = files[sheet] else { return files }
        var before = "", css = whole, after = ""
        if sheet.hasSuffix(".html") {
            guard let m = whole.firstMatch(of: #/(?is)<style\b[^>]*>(.*?)<\/style>/#) else { return files }
            (before, css, after) = (String(whole[..<m.1.startIndex]), String(m.1), String(whole[m.1.endIndex...]))
        }
        let all = files.filter { $0.key.hasSuffix(".css") }.values.joined(separator: "\n") + "\n" + (sheet.hasSuffix(".html") ? css : "")
        var top = "", end = ""

        if js.contains(#/<canvas\b|createElement\(\s*["']canvas/#), !all.contains(#/\bcanvas\b[^{}]*\{[^}]*max-width/#) { top += "canvas { max-width: 100%; height: auto; }\n" }
        if html.contains(#/(?i)<img\b/#), !all.contains("max-width: 100%"), !all.contains("max-width:100%") { top += "img { max-width: 100%; height: auto; }\n" }

        // shown by its style, it must still be able to win over the class
        let strong = js.contains("style.display") ? "" : " !important"
        if !js.contains("IntersectionObserver") {
            for name in ["hidden", "hide"] where js.contains(try! Regex(#"\bclass\s*=\s*["'](?:[^"']*\s)?\#(name)(?:\s[^"']*)?["']|classList\.\w+\([^)]*["']\#(name)["']"#)) {
                let rules = all.matches(of: try! Regex(#"([^{}]*)\.\#(name)(?![\w-])([^{}]*)\{([^}]*)\}"#)).map { ($0.output[1].substring ?? "", $0.output[2].substring ?? "", $0.output[3].substring ?? "") }
                // one that fades or slides knows what it's doing
                guard rules.allSatisfy({ $0.2.contains(#/display\s*:\s*none/#) }) else { continue }
                let plain = rules.contains { r in r.2.contains("!important") && (r.0.split(separator: ",", omittingEmptySubsequences: false).last ?? "").allSatisfy(\.isWhitespace) }
                if !plain, !(strong.isEmpty && !rules.isEmpty) { end += ".\(name) { display: none\(strong); }\n" }
            }
        }
        if html.contains(#/<[a-zA-Z][^<>]*\shidden(?:\s|>|=)/#), !all.contains("[hidden]"), !strong.isEmpty { end += "[hidden] { display: none !important; }\n" }
        guard !(top + end).isEmpty else { return files }
        var at = css.startIndex   // imports have to stay first
        for m in css.matches(of: #/@(?:import|charset)\b[^;]*;/#) { at = m.range.upperBound }
        css.insert(contentsOf: (at == css.startIndex ? "" : "\n") + top, at: at)
        if !end.isEmpty { css += (css.hasSuffix("\n") ? "" : "\n") + "\n" + end }
        files[sheet] = before + css + after
        return files
    }

    /// A game that only listens to the arrow keys takes swipes for them.
    private static func swiped(_ files: [String: String]) -> [String: String] {
        let code = files.filter { $0.key.hasSuffix(".js") || $0.key.hasSuffix(".html") }, all = code.values.joined(separator: "\n")
        guard all.contains("keydown"), all.contains("ArrowLeft"), all.contains("ArrowUp"),
              !all.contains(#/(?i)touchstart|touchend|touchmove|pointerdown|pointermove|swipe|<button[^>]*(?:id|class|aria-label|data-\w+)\s*=\s*["'][^"']*\b(?:up|left)\b/#),
              let to = code.keys.filter({ $0.hasSuffix(".js") && code[$0]!.contains("ArrowLeft") }).sorted().first ?? code.keys.filter({ $0.hasSuffix(".html") && code[$0]!.contains("ArrowLeft") }).sorted().first
        else { return files }
        var files = files
        for f in code.keys {   // what it tells the player
            files[f] = files[f]!.replacing(#/\b([Uu])se (the )?([Aa]rrow [Kk]eys)\b/#) { m in "\(m.1 == "U" ? "S" : "s")wipe or use \(m.2 ?? "")\(m.3)" }
        }
        let script = """
        // Swipes work like the arrow keys
        (() => {
          const codes = { ArrowLeft: 37, ArrowUp: 38, ArrowRight: 39, ArrowDown: 40 };
          const send = (type, key) => document.body.dispatchEvent(new KeyboardEvent(type, { key, code: key, keyCode: codes[key], bubbles: true, cancelable: true }));
          const field = document.querySelector('canvas, [id*="board" i], [id*="grid" i], [class*="board" i], [class*="grid" i]');
          if (field) field.style.touchAction = 'none';
          let from = null, held = null;
          addEventListener('touchstart', e => { from = e.touches[0]; }, { passive: true });
          addEventListener('touchmove', e => {
            const to = e.touches[0], x = to.clientX - from.clientX, y = to.clientY - from.clientY;
            if (Math.hypot(x, y) < 24) return;
            const key = Math.abs(x) > Math.abs(y) ? (x > 0 ? 'ArrowRight' : 'ArrowLeft') : (y > 0 ? 'ArrowDown' : 'ArrowUp');
            from = to;
            if (key === held) return;
            if (held) send('keyup', held);
            send('keydown', held = key);
          }, { passive: true });
          addEventListener('touchend', () => { if (held) send('keyup', held); held = null; });
        })();

        """
        if to.hasSuffix(".js") { files[to]! += (files[to]!.hasSuffix("\n") ? "" : "\n") + "\n" + script }
        else if let r = files[to]!.range(of: "</body>", options: [.caseInsensitive, .backwards]) { files[to]!.insert(contentsOf: "<script>\n" + script + "</script>\n", at: r.lowerBound) }
        else { files[to]! += "\n<script>\n" + script + "</script>\n" }
        return files
    }

    /// "// like this" → "/* like this */", where a stylesheet has it on a line of its own or after a rule.
    private static func styleComments(_ css: String) -> String {
        guard css.contains("//") else { return css }
        var inside = false
        return css.components(separatedBy: "\n").map { line in
            var line = line
            if !inside, let r = line.range(of: #"(?:^|(?<=[;{}]))\s*//"#, options: .regularExpression), !line[..<r.lowerBound].contains("/*") {
                let said = line[r.upperBound...].replacingOccurrences(of: "*/", with: "").replacingOccurrences(of: "/*", with: "").trimmingCharacters(in: .whitespaces)
                line = line[..<r.upperBound].dropLast(2) + "/* " + said + " */"
            }
            // whether a comment is still open where the line ends
            var rest = line[...]
            while let r = rest.range(of: inside ? "*/" : "/*") { inside.toggle(); rest = rest[r.upperBound...] }
            return line
        }.joined(separator: "\n")
    }

    // MARK: What a page mustn't have

    /// Places where the code says what should be there instead of being it.
    public static func leftOut(_ code: String) -> [String] {
        let signs = [#"(?i)(//|/\*|<!--|#)[^\n]{0,40}\b(rest of|remaining|existing|other|more|previous|same)\b[^\n]{0,30}\b(code|content|here|styles?|sections?|items?|products?|as before|unchanged)\b[^\n]{0,30}"#,
                     #"(?i)(//|/\*|<!--)\s*(todo|fixme|add your|your code|insert|implement|placeholder)[^\n]{0,50}"#,
                     #"(?i)lorem ipsum[^\n<]{0,20}"#]
        var out: [String] = []
        for s in signs {
            var from = code.startIndex
            while out.count < 4, let r = code.range(of: s, options: .regularExpression, range: from..<code.endIndex) {
                let found = code[r].trimmingCharacters(in: .whitespaces)
                if !out.contains(found) { out.append(found) }
                from = r.upperBound
            }
        }
        return out
    }

    /// Mistakes that can be read off the code and that a page hides: it runs, but not as meant.
    /// `at` is the piece of code each one is about.
    public static func slips(_ files: [String: String]) -> [(text: String, file: String, at: String)] {
        var out: [(text: String, file: String, at: String)] = []
        let pages = files.filter { $0.key.hasSuffix(".html") || $0.key.hasSuffix(".htm") }
        let code = files.filter { $0.key.hasSuffix(".js") || pages[$0.key] != nil }.sorted { $0.key < $1.key }
        for (file, js) in code {
            if let r = js.range(of: #"Math\.random\s*[*/+<>-]"#, options: .regularExpression) {
                out.append(("Math.random is missing its brackets, Math.random(), so this isn't a number", file, String(js[r])))
            }
            var seen: Set<String> = [], twice: Set<String> = []
            for m in js.matches(of: #/(?m)^(?:async )?function ([A-Za-z_$][\w$]*)/#) {
                let name = String(m.1)
                if !seen.insert(name).inserted, twice.insert(name).inserted {
                    out.append(("function \(name) is written twice, and only the last one runs: keep one", file, String(m.0)))
                }
            }
        }
        // what starts hidden and no script ever shows
        let all = code.map { $0.value.replacing(#/\b(?:id|class)\s*=\s*(?:"[^"]*"|'[^']*')/#, with: "") }.joined(separator: "\n")
        for (file, html) in pages.sorted(by: { $0.key < $1.key }) {
            for m in html.matches(of: #/<[a-zA-Z][^<>]*\bid\s*=\s*["']([\w-]+)["'][^<>]*>/#) {
                let tag = String(m.0), id = String(m.1)
                guard tag.contains(#/\bclass\s*=\s*["'](?:[^"']*\s)?(?:hidden|hide)(?:\s[^"']*)?["']|\bstyle\s*=\s*["'][^"']*display:\s*none|\shidden(?:\s|>|=)/#), !Self.shows(id, tag, in: all, html) else { continue }
                out.append(("#\(id) starts hidden and nothing ever shows it, with all that's in it. If it's the first screen, don't hide it", file, tag))
            }
        }
        // classes a script switches that no style knows (a style sheet from elsewhere might)
        let away = pages.values.contains { $0.contains(#/(?i)<(?:link|script)\b[^>]*\bhttps?:\/\/(?!fonts\.)/#) }
        if !away, !pages.isEmpty {
            var styles = files.filter { $0.key.hasSuffix(".css") }.values.joined(separator: "\n")
            for p in pages.values { for m in p.matches(of: #/(?is)<style\b[^>]*>(.*?)<\/style>/#) { styles += "\n" + m.1 } }
            let scripts = code.map(\.value).joined(separator: "\n")
            let looks: Set<String> = ["active", "hidden", "hide", "show", "visible", "open", "closed", "collapsed", "expanded", "selected", "current", "disabled"]
            for (file, js) in code {
                var names: [String] = [], first = ""
                for m in js.matches(of: #/classList\.(?:add|remove|toggle)\(\s*["']([A-Za-z_][\w-]*)["']/#) {
                    let n = String(m.1), e = NSRegularExpression.escapedPattern(for: n)
                    func has(_ s: String, _ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }
                    if names.contains(n) || has(styles, "\\.\(e)(?![\\w-])") || has(scripts, "[\"'`][^\"'`\\n]*\\.\(e)(?![\\w-])") { continue }
                    if !looks.contains(n), has(scripts, "contains\\(\\s*[\"']\(e)[\"']") { continue }   // only a note to itself
                    if names.isEmpty { first = String(m.0) }
                    names.append(n)
                }
                guard !names.isEmpty else { continue }
                let some = names.prefix(4).map { "." + $0 }.joined(separator: ", ")
                out.append(("The script switches \(some), but the styles have no rule for \(names.count == 1 ? "it" : "them"), so nothing on the page changes. Add one (a screen that isn't in use: display: none)", file, first))
            }
        }
        return out
    }

    /// Whether a script (or a label, a popover button) may show what has this id. When it's not clear, it may.
    private static func shows(_ id: String, _ tag: String, in js: String, _ html: String) -> Bool {
        let e = NSRegularExpression.escapedPattern(for: id)
        func has(_ s: String, _ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }
        if has(html, "(?:popovertarget|commandfor|for|href)\\s*=\\s*[\"']#?\(e)[\"']") || has(js, "(?:getElementById|querySelector|querySelectorAll)\\([^)\\n]*(?:\\$\\{|\\+)") { return true }
        // by another of its classes, or by what it is
        let others = (tag.firstMatch(of: #/\bclass\s*=\s*["']([^"']*)["']/#)?.1.split(separator: " ").map(String.init) ?? []).filter { $0 != "hidden" && $0 != "hide" }.map { "\\." + NSRegularExpression.escapedPattern(for: $0) }
        let kind = tag.dropFirst().prefix { $0.isLetter }
        if has(js, "[\"'`][^\"'`\\n]*(?:\((others + ["\\.hidden", "\\.hide", "(?<![\\w.#-])\(kind)"]).joined(separator: "|")))(?![\\w-])[^\"'`\\n]*[\"'`]\\s*\\)") { return true }
        var named = 0, vars: [String] = []
        for m in js.matches(of: #/([\w$]+)\s*[=:]\s*(?:document\.)?(?:getElementById|querySelector|\$)\(\s*["'`]#?([\w-]+)["'`]\s*\)\s*[;,\n}]/#) where m.2 == id { named += 1; vars.append(String(m.1)) }
        let uses = js.components(separatedBy: "\"\(id)\"").count + js.components(separatedBy: "'\(id)'").count + js.components(separatedBy: "'#\(id)'").count + js.components(separatedBy: "\"#\(id)\"").count - 4
        if uses > named { return true }   // looked up in another way
        return vars.contains { v in
            let n = NSRegularExpression.escapedPattern(for: v)
            return has(js, "(?<![\\w$])\(n)\\s*(?:\\?\\.|\\.)\\s*(?:classList|className|style|hidden|show|toggle|removeAttribute|setAttribute|toggleAttribute|animate)")
                || has(js, "[(,\\[]\\s*\(n)\\s*[,)\\]]")   // handed to something that may
        }
    }

    /// The local files a page links that aren't there.
    public static func missing(_ html: String, having files: Set<String>) -> [String] {
        var out: [String] = []
        var from = html.startIndex
        let tags = #"<(?:link|script|img|source|audio|video|iframe)\b[^>]*?\b(?:href|src)\s*=\s*["']([^"'#?]+)"#
        while let r = html.range(of: tags, options: [.regularExpression, .caseInsensitive], range: from..<html.endIndex) {
            from = r.upperBound
            guard let q = html[r].lastIndex(where: { $0 == "\"" || $0 == "'" }) else { continue }
            var name = String(html[html.index(after: q)..<r.upperBound])
            if name.contains(":") || name.hasPrefix("//") || name.contains("${") || name.contains("{{") { continue }
            while name.hasPrefix("./") { name.removeFirst(2) }
            while name.hasPrefix("/") { name.removeFirst() }
            if !name.isEmpty, !files.contains(name), !out.contains(name) { out.append(name) }
        }
        return out
    }
}

/// JSON that stops in the middle, as a tool call does when the reply hits its length limit
/// (or while it's still being written).
public enum PartialJSON {
    /// The same JSON with everything open closed; what was only half there (a key without its
    /// value) is left out. Nil when it isn't an object.
    public static func closing(_ text: String) -> String? {
        let b = Array(text.utf8)
        guard let start = b.firstIndex(where: { $0 != 0x20 && $0 != 0x0A && $0 != 0x0D && $0 != 0x09 }), b[start] == UInt8(ascii: "{") else { return nil }
        var out: [UInt8] = []
        out.reserveCapacity(b.count + 8)
        var stack: [UInt8] = []          // what closes each open bracket
        var inString = false
        var safe = 0, safeStack: [UInt8] = []   // where the JSON could end, and what's open there
        var i = start
        var afterColon = false
        while i < b.count {
            let c = b[i]
            if inString {
                if c == UInt8(ascii: "\\") {
                    let need = i + 1 < b.count && b[i + 1] == UInt8(ascii: "u") ? 6 : 2
                    if i + need > b.count { break }   // half an escape
                    out += b[i..<(i + need)]
                    i += need
                    continue
                }
                out.append(c)
                if c == UInt8(ascii: "\"") {
                    inString = false
                    if afterColon || stack.last == UInt8(ascii: "]") { safe = out.count; safeStack = stack; afterColon = false }
                }
                i += 1
                continue
            }
            out.append(c)
            switch c {
            case UInt8(ascii: "\""): inString = true
            case UInt8(ascii: "{"): stack.append(UInt8(ascii: "}")); safe = out.count; safeStack = stack; afterColon = false
            case UInt8(ascii: "["): stack.append(UInt8(ascii: "]")); safe = out.count; safeStack = stack; afterColon = false
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                guard stack.popLast() == c else { return nil }
                safe = out.count; safeStack = stack; afterColon = false
            case UInt8(ascii: ":"): afterColon = true
            case UInt8(ascii: ","):
                // what's before a comma was whole (numbers, true, null)
                safe = out.count - 1; safeStack = stack; afterColon = false
            default: break
            }
            i += 1
        }
        if stack.isEmpty, !inString { return String(decoding: out, as: UTF8.self) }
        if inString, afterColon || stack.last == UInt8(ascii: "]") {
            // a value that was still being written: keep what there is of it (whole letters)
            var kept = out
            while let l = kept.last, l & 0xC0 == 0x80 { kept.removeLast() }
            if let l = kept.last, l >= 0xC0 { kept.removeLast() } else { kept = out }
            if String(validatingUTF8: kept.map { CChar(bitPattern: $0) } + [0]) == nil { kept = out }
            return String(decoding: kept, as: UTF8.self) + "\"" + String(decoding: stack.reversed(), as: UTF8.self)
        }
        return String(decoding: out[..<safe], as: UTF8.self) + String(decoding: safeStack.reversed(), as: UTF8.self)
    }

    /// The arguments so far of a call that's still being written.
    public static func value(_ text: String) -> JSONValue? { JSONValue.parse(text) ?? closing(text).flatMap(JSONValue.parse) }
}
