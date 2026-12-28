/*
 * SourceTrial.swift — what made it say that: the answer is written again with everything it
 * had, then once more without each of its sources, and the versions are held against the
 * first. Only sentences that come back when nothing was changed count, so that a model which
 * words things differently each time isn't mistaken for one that needed a source.
 */

import Foundation

// MARK: - What it was given

/// One thing an answer was written from: a page, a file, a tool's result.
public struct TrialSource: Codable, Hashable, Sendable, Identifiable {
    /// The number the answer cites it by.
    public var id: Int
    public var title: String
    /// Empty for a file or a tool's result.
    public var url: String
    /// "wikipedia.org", "PDF"
    public var place: String
    /// What the model is shown of it, with its heading.
    public var text: String
    /// A picture, given as it is.
    public var picture: Attachment?

    public init(id: Int, title: String, url: String = "", place: String = "", text: String, picture: Attachment? = nil) {
        self.id = id; self.title = title; self.url = url; self.place = place; self.text = text; self.picture = picture
    }
}

/// Everything an answer was written from, so that it can be written again.
public struct TrialMaterial: Codable, Hashable, Sendable {
    public struct Turn: Codable, Hashable, Sendable {
        public var asked: Bool
        public var text: String
        public init(asked: Bool, text: String) { self.asked = asked; self.text = text }
    }
    public var system: String
    /// What was said before the question.
    public var before: [Turn]
    /// The question's message up to its sources, and after them.
    public var opening: String
    public var closing: String
    public var sources: [TrialSource]

    public init(system: String, before: [Turn] = [], opening: String, closing: String = "", sources: [TrialSource]) {
        self.system = system; self.before = before; self.opening = opening; self.closing = closing; self.sources = sources
    }

    /// Most sources that are left out in turn.
    public static let most = 6

    /// What a model is sent, without one of the sources; the others stay word for word the same.
    public func messages(without id: Int? = nil) -> [Message] {
        let left = sources.filter { $0.id != id }
        let texts = left.map(\.text).filter { !$0.isEmpty }
        // a picture on its own has no words that could be missed
        let none = sources.contains { !$0.text.isEmpty } ? "(none)" : ""
        let ask = opening + (texts.isEmpty ? none : texts.joined(separator: "\n\n")) + closing
        return before.map { $0.asked ? .user($0.text) : Message(role: .assistant, parts: [.text($0.text)]) } + [.user(ask, attachments: left.compactMap(\.picture))]
    }

    /// The sources to try: those the answer cites first, as many as are tried at most, in their own order.
    public func tried(for answer: String) -> [TrialSource] {
        guard sources.count > Self.most else { return sources }
        let cited = Self.cited(in: answer)
        let first = sources.filter { cited.contains($0.id) } + sources.filter { !cited.contains($0.id) }
        let chosen = Set(first.prefix(Self.most).map(\.id))
        return sources.filter { chosen.contains($0.id) }
    }

    /// The numbers in [1], [2, 3] and [[1]](…).
    static func cited(in answer: String) -> Set<Int> {
        var out = Set<Int>()
        for m in answer.matches(of: #/\[(\d+(?:,\s*\d+)*)\]/#) { for n in m.1.split(whereSeparator: { !$0.isNumber }) { if let i = Int(n) { out.insert(i) } } }
        return out
    }

    /// What all the runs take together: once with everything, once without each source.
    /// `reply`: tokens the first answer took, its thinking included.
    public func usage(trying ids: [Int], reply: Int) -> Usage {
        let texts = sources.map { ($0.id, SendPlan.tokens($0.text) + ($0.picture == nil ? 0 : 1_100)) }
        let fixed = SendPlan.tokens(system) + SendPlan.tokens(opening) + SendPlan.tokens(closing) + before.reduce(0) { $0 + SendPlan.tokens($1.text) + 6 } + 20
        let all = texts.reduce(fixed) { $0 + $1.1 }
        let input = ids.reduce(all) { sum, id in sum + all - (texts.first { $0.0 == id }?.1 ?? 0) }
        return Usage(inputTokens: input, outputTokens: reply * (ids.count + 1))
    }

    /// The same with its parts cut so that each run fits in `tokens`. Every source keeps its
    /// share; what is cut is the same in every run.
    public func fitting(_ tokens: Int, question: String) -> TrialMaterial {
        func size(_ m: TrialMaterial) -> Int { TokenCount.estimate(m.system) + 32 + TokenCount.estimate(m.messages()) }
        var out = self
        while size(out) > tokens, !out.before.isEmpty { out.before.removeFirst() }
        guard size(out) > tokens else { return out }
        let texts = out.sources.filter { !$0.text.isEmpty }
        guard !texts.isEmpty else { return out }
        var room = tokens - (size(out) - texts.reduce(0) { $0 + TokenCount.estimate($1.text) + 2 })
        // the short ones stay whole, the long ones share what's left
        var left = texts.count
        for s in texts.sorted(by: { TokenCount.estimate($0.text) < TokenCount.estimate($1.text) }) {
            let share = max(60, room / max(1, left))
            let cost = TokenCount.estimate(s.text)
            if cost > share, let k = out.sources.firstIndex(where: { $0.id == s.id }) {
                let head = s.text.prefix { !$0.isNewline }
                let page = SourcePage(id: s.id, title: "", site: "", text: String(s.text.dropFirst(head.count)))
                let found = SourceReading.pieces([page], question: question, tokens: max(40, share - TokenCount.estimate(String(head))))
                out.sources[k].text = head + "\n" + (found.first?.text.dropFirst(SourceReading.header(page).count) ?? "")
            }
            room -= min(cost, share)
            left -= 1
        }
        return out
    }
}

// MARK: - From a chat

extension TrialMaterial {
    /// Tools whose result is something the answer was written from. What a tool did ("Reminder
    /// added") isn't.
    public static func isSource(_ tool: String) -> Bool {
        ["web_search", "fetch_page", "offline_lookup", "read_file", "browser_open", "browser_read", "github_api", "ssh_run", "run_shortcut", "calendar_events", "reminders_list", "weather",
         "places_search", "directions", "contacts_search", "search_photos", "scan_document", "run_python", "run_javascript", "pc_agent_status"].contains(tool) || tool.contains("__")
    }

    /// What the tools found between the question and the reply, one source for each page,
    /// article or result. Pages of web searches keep the numbers the reply cites them by.
    /// `title`: a result's name for people ("Weather in Rome").
    public static func sources(of messages: [Message], title: (ToolCall) -> String) -> [TrialSource] {
        var calls: [String: ToolCall] = [:]
        for m in messages { for c in m.toolCalls { calls[c.id] = c } }
        let results = messages.flatMap(\.toolResults).filter { !$0.isError && !$0.content.isEmpty }.compactMap { r in calls[r.callId].map { ($0, r.content) } }
        var out: [TrialSource] = []

        func add(_ name: String, _ url: String, _ place: String, _ text: String) {
            if !url.isEmpty, let k = out.firstIndex(where: { same($0.url, url) }) { out[k].text += "\n" + text; return }
            let id = out.count + 1
            out.append(TrialSource(id: id, title: name, url: url, place: place, text: "[\(id)] \(name)\(place.isEmpty ? "" : " — \(place)")\n\(text)"))
        }
        // the searches first: the reply counts only their pages
        for (call, text) in results where call.name == "web_search" {
            let pages = searchPages(text)
            for p in pages where !out.contains(where: { $0.url == p.url }) { add(p.title, p.url, site(p.url), p.text) }
        }
        for (call, text) in results where call.name != "web_search" && isSource(call.name) {
            if call.name == "fetch_page", let p = SourceReading.pageParts(text) {
                let lines = p.head.split(separator: "\n")
                func value(_ key: String) -> String? { lines.first { $0.hasPrefix(key) }.map { $0.dropFirst(key.count).trimmingCharacters(in: .whitespaces) } }
                let url = value("URL:") ?? call.arguments["url"]?.stringValue ?? ""
                add(value("Title:") ?? site(url), url, site(url), p.body)
            } else if call.name == "offline_lookup", text.hasPrefix("## ") {
                for part in ("\n\n" + text).components(separatedBy: "\n\n## ").dropFirst() {
                    let name = String(part.prefix { !$0.isNewline }), body = String(part.dropFirst(name.count + 1))
                    if name.hasSuffix(")"), let open = name.lastIndex(of: "(") {
                        add(name[..<open].trimmingCharacters(in: .whitespaces), "", String(name[name.index(after: open)...].dropLast()), body)
                    } else { add(name, "", "", body) }
                }
            } else { add(title(call), "", "", text) }
        }
        return out
    }

    /// "1. Title\n   https://…\n   snippet" blocks, as web_search writes them.
    static func searchPages(_ text: String) -> [(title: String, url: String, text: String)] {
        var out: [(title: String, url: String, text: String)] = []
        let lines = text.components(separatedBy: "\n")
        for (i, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let next = i + 1 < lines.count ? lines[i + 1].trimmingCharacters(in: .whitespaces) : ""
            if let dot = line.firstIndex(of: "."), Int(line[..<dot]) != nil, next.hasPrefix("http") || next.hasPrefix("zim://") {
                out.append((line[line.index(after: dot)...].trimmingCharacters(in: .whitespaces), next, ""))
            } else if !out.isEmpty, line != out[out.count - 1].url, !line.isEmpty {
                out[out.count - 1].text += (out[out.count - 1].text.isEmpty ? "" : "\n") + line
            }
        }
        return out
    }

    private static func site(_ url: String) -> String {
        let h = URL(string: url)?.host ?? ""
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    /// The same page, whatever stands at the end of its address.
    private static func same(_ a: String, _ b: String) -> Bool {
        func bare(_ s: String) -> Substring {
            var t = s.prefix { $0 != "#" }
            while t.hasSuffix("/") { t = t.dropLast() }
            for p in ["https://", "http://", "www."] where t.hasPrefix(p) { t = t.dropFirst(p.count) }
            return t
        }
        return bare(a) == bare(b)
    }
}

// MARK: - An answer's sentences

/// A sentence of an answer, as it's read.
public struct AnswerLine: Codable, Hashable, Sendable, Identifiable {
    public enum Place: Codable, Hashable, Sendable { case text, heading, item }
    public var id: Int
    public var text: String
    /// Sentences with the same number stand in one paragraph.
    public var paragraph: Int
    public var place: Place

    public init(id: Int, text: String, paragraph: Int, place: Place = .text) { self.id = id; self.text = text; self.paragraph = paragraph; self.place = place }

    /// The sentences of an answer in Markdown; code, sums and rules are left out, a table's
    /// row is one line.
    public static func all(in answer: String) -> [AnswerLine] {
        var out: [AnswerLine] = [], paragraph = 0
        func add(_ text: String, _ place: Place, whole: Bool = false) {
            let plain = bare(text)
            let t = ReadText(plain, longest: 1_000)
            let parts = whole ? [plain] : t.ranges.indices.map(t.sentence)
            for p in parts where p.contains(where: { $0.isLetter || $0.isNumber }) { out.append(AnswerLine(id: out.count, text: p, paragraph: paragraph, place: place)) }
            paragraph += 1
        }
        func go(_ blocks: [MarkdownBlock]) {
            for b in blocks {
                switch b {
                case .heading(_, let t): add(t, .heading, whole: true)
                case .paragraph(let t): add(t, .text)
                case .list(let items): for i in items { add(i.text, .item) }
                case .quote(let inner): go(inner)
                case .table(let header, _, let rows):
                    for r in rows {
                        // "Height: 330 m, Built: 1889" says more than its cells do
                        let cells = r.enumerated().compactMap { i, cell -> String? in
                            let c = bare(cell), h = header.indices.contains(i) ? bare(header[i]) : ""
                            return c.isEmpty ? nil : i == 0 || h.isEmpty ? c : "\(h): \(c)"
                        }
                        add(cells.joined(separator: ", "), .item, whole: true)
                    }
                case .code, .math, .rule: continue
                }
            }
        }
        go(Markdown.parse(answer))
        return out
    }

    /// Without citations, links' addresses and marks.
    static func bare(_ s: String) -> String {
        AnswerShape.plain(s.replacingOccurrences(of: "\n", with: " "))
            .replacingOccurrences(of: #"\s*\[\d+(?:,\s*\d+)*\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?<![\w*])[*_](\S(?:[^*_]*\S)?)[*_](?![\w*])"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "`", with: "").replacingOccurrences(of: "**", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Holding two versions against each other

/// What became of a sentence in another version of the answer.
public enum LineChange: Codable, Hashable, Sendable {
    case same
    /// It's about the same, but says this now.
    case now(String)
    case gone
}

public enum SourceTrial {
    /// For each sentence, what became of it in the other version. Nil for what can't be
    /// compared: headings, and lines that carry no words of their own.
    public static func compare(_ lines: [AnswerLine], with other: String) -> [LineChange?] {
        let theirs = AnswerLine.all(in: other).filter { $0.place != .heading }
        var pool: [(text: String, meaning: Meaning)] = theirs.map { ($0.text, Meaning($0.text)) }
        // one sentence may have become two
        for (a, b) in zip(theirs, theirs.dropFirst()) where a.paragraph == b.paragraph { let t = a.text + " " + b.text; pool.append((t, Meaning(t))) }
        let mine = lines.map { $0.place == .heading ? nil : Meaning($0.text) }
        // "Yes." is all there is: then it's compared as it stands
        guard mine.contains(where: { $0.map(carries) == true }) else {
            return lines.map { l in l.place == .heading ? nil : wordForWord(l.text, theirs.map(\.text)) }
        }
        return mine.map { m in
            guard let mine = m, carries(mine) else { return nil }
            var best: (Fit, String)?
            for (k, p) in pool.enumerated() {
                let f = Fit(mine, p.meaning, joined: k >= theirs.count)
                // a single sentence wins over two that say no more
                if best == nil || f.isBetter(than: best!.0) { best = (f, p.text) }
            }
            guard let best else { return .gone }
            return best.0.isSame ? .same : best.0.isAbout ? .now(best.1) : .gone
        }
    }

    /// Enough in it to be found again.
    private static func carries(_ m: Meaning) -> Bool { m.words.count + m.quantities.count >= 2 || m.quantities.contains(where: \.isTelling) }

    /// For an answer with next to nothing in it: the same words in one of the other's sentences, or what it says instead.
    private static func wordForWord(_ text: String, _ others: [String]) -> LineChange {
        func words(_ s: String) -> Set<String> { Set(Quantity.fold(s).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)) }
        let mine = words(text), denies = Meaning(text).denies
        let same = others.contains { o in
            let theirs = words(o)
            return !theirs.isEmpty && Meaning(o).denies == denies && (mine.isSubset(of: theirs) || theirs.isSubset(of: mine))
        }
        if same { return .same }
        return others.first.map { .now($0) } ?? .gone
    }

    /// How much of one sentence another one says.
    struct Fit {
        var isSame: Bool
        var isAbout: Bool
        var score: Double

        init(_ a: Meaning, _ b: Meaning, joined: Bool) {
            let words = a.share(in: b)
            let figures = a.quantities.isEmpty ? nil : Double(a.quantities.filter { q in b.quantities.contains { q.says($0) } }.count) / Double(a.quantities.count)
            // "Eiffel" stands for "Gustave Eiffel"
            let names = a.names.isEmpty ? nil : Double(a.names.filter { n in let w = Meaning.nameWords(n); return w.isEmpty || w.contains(where: b.has) }.count) / Double(a.names.count)
            var sum = 0.0, weight = 0.0
            if !a.words.isEmpty { sum += words * 0.6; weight += 0.6 }
            if let figures { sum += figures * 0.25; weight += 0.25 }
            if let names { sum += names * 0.15; weight += 0.15 }
            score = weight == 0 ? 0 : sum / weight
            let agree = a.denies == b.denies || (joined && b.denies)
            // figures that agree say more than the words around them: "revenue rose 12% to $4.2bn"
            let telling = a.quantities.filter(\.isTelling), held = telling.filter { q in b.quantities.contains { q.says($0) } }
            let exact = held.contains { $0.isRare && $0.kind != .date }   // not a year: many sentences have the same
            let least = held.count < max(1, telling.count) ? 0.6 : held.count > 1 ? 0.1 : exact && a.words.count < 2 ? 0 : 0.6
            isSame = (a.words.isEmpty || words >= least) && (figures ?? 1) == 1 && (names ?? 1) == 1 && agree
            // one of them has changed, the others are still there
            let alike = held.count > 0 && telling.count > 1 && words > 0 && telling.allSatisfy { q in b.quantities.contains { q.isLike($0) } }
            isAbout = score >= 0.4 && (words >= 0.3 || a.words.isEmpty) || exact || alike
            if !agree { score *= 0.9 }
        }

        func isBetter(than other: Fit) -> Bool {
            if isSame != other.isSame { return isSame }
            if isAbout != other.isAbout { return isAbout }
            return score > other.score + 1e-9
        }
    }
}

/// What the versions say together.
public struct TrialResult: Hashable, Sendable {
    public enum Verdict: Hashable, Sendable {
        /// Something changes without one of them.
        case depends
        /// Nothing does: it would have said it anyway.
        case anyway
        /// It says too little twice to tell.
        case unsteady
    }
    public var lines: [AnswerLine]
    /// The sentences that came back when nothing was left out. The others change by themselves.
    public var steady: Set<Int>
    /// Those that were compared at all.
    public var compared: Set<Int>
    /// By source, then by sentence: what became of it. Only sentences that changed.
    public var effects: [Int: [Int: LineChange]]

    /// `again`: the answer written once more with everything. `without`: by the source left out.
    public init(answer: String, again: String, without: [Int: String]) {
        lines = AnswerLine.all(in: answer)
        let control = SourceTrial.compare(lines, with: again)
        compared = Set(lines.indices.filter { control[$0] != nil })
        let same = Set(lines.indices.filter { control[$0] == .same })
        steady = same
        effects = [:]
        for (id, text) in without {
            var changed: [Int: LineChange] = [:]
            for (i, c) in SourceTrial.compare(lines, with: text).enumerated() where same.contains(i) { if let c, c != .same { changed[i] = c } }
            effects[id] = changed
        }
    }

    public var verdict: Verdict {
        if effects.values.contains(where: { !$0.isEmpty }) { return .depends }
        return steady.isEmpty || Double(steady.count) < Double(compared.count) * 0.34 ? .unsteady : .anyway
    }

    /// The sources a sentence changes without, by number.
    public func sources(of line: Int) -> [Int] { effects.filter { $0.value[line] != nil }.keys.sorted() }
}
