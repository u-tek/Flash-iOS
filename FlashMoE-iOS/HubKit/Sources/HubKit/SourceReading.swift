// SourceReading — fitting web pages into a model's context: how much room there is, which
// sentences of each page bear on the question, and what a lighter model picked out of them.
//
// Everything that reaches the model is the page's own sentences, never a retelling, so its
// source numbers and quotes can still be checked against the page.

import Foundation

// MARK: - Counting

public enum TokenCount {
    /// About how many tokens a model makes of a text, on the high side: checked against
    /// Qwen's and LFM's tokenizers in English, Russian, Chinese, Japanese, code and tables.
    public static func estimate(_ text: String) -> Int {
        var c = Counter()
        for s in text.unicodeScalars { c.add(s) }
        return c.tokens
    }

    /// As much of the start of a text as fits, cut between words.
    public static func head(_ text: String, tokens: Int) -> String {
        var c = Counter()
        let u = text.unicodeScalars
        var space = u.startIndex, i = u.startIndex
        while i < u.endIndex {
            c.add(u[i])
            if c.tokens > tokens {
                // no spaces to cut at (Chinese, a long address): cut right here
                let cut = space > u.startIndex ? space : i
                return String(text[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if u[i].properties.isWhitespace { space = i }
            i = u.index(after: i)
        }
        return text
    }

    /// A chat's messages: what was said, the tools' calls and what they gave back.
    public static func estimate(_ messages: [Message]) -> Int {
        messages.reduce(0) { sum, m in
            var n = 6 + estimate(m.text)
            for c in m.toolCalls { n += 12 + estimate(c.name) + estimate(c.argumentsJSON) }
            for r in m.toolResults { n += 8 + estimate(r.content) }
            return sum + n
        }
    }

    /// What a request's instructions and tools take before its first message.
    public static func fixed(_ r: ChatRequest) -> Int {
        var n = 16 + estimate(r.system ?? "")
        for t in r.tools { n += 24 + estimate(t.name) + estimate(t.description) + estimate(t.parameters.jsonString) }
        return n
    }

    private struct Counter {
        private var sum = 0.0
        /// Letters of the word being read.
        private var word = 0

        var tokens: Int { Int((sum + Self.cost(word)) * 1.03) + 1 }

        private static func cost(_ letters: Int) -> Double {
            letters == 0 ? 0 : letters <= 6 ? 1 : 1 + Double(letters - 6) * 0.28
        }

        mutating func add(_ s: Unicode.Scalar) {
            let v = s.value
            if (65...90).contains(v) || (97...122).contains(v) { word += 1; return }
            sum += Self.cost(word)
            word = 0
            switch v {
            case 32: sum += 0.12
            case 9, 10, 13: sum += 0.7
            case 48...57: sum += 1          // many tokenizers take digits one by one
            case 0..<128: sum += 1
            case 0x2E80..<0xA4D0, 0xAC00..<0xD7B0, 0x20000...: sum += 1
            case 128..<0x250: sum += 0.9
            case 0x250..<0x2000: sum += 0.5   // Greek, Cyrillic, Arabic, Hindi…
            default: sum += 1.2
            }
        }
    }
}

// MARK: - Pages

/// A search result, and its page's text when that could be read.
public struct SourcePage: Hashable, Sendable {
    /// The [n] it is cited as.
    public var id: Int
    public var title: String
    public var site: String
    public var snippet: String
    public var text: String?
    public init(id: Int, title: String, site: String, snippet: String = "", text: String? = nil) {
        self.id = id; self.title = title; self.site = site; self.snippet = snippet; self.text = text
    }
}

/// A page as sentences, with the line each stands on.
public struct PageText: Sendable {
    public let sentences: [String]
    let lines: [Int]
    let costs: [Int]
    /// Neighbouring sentences that are about one thing, near enough: what's ranked.
    let groups: [Range<Int>]

    public init(_ text: String, groupCharacters: Int = 420) {
        var s: [String] = [], l: [Int] = []
        for (i, line) in text.split(whereSeparator: \.isNewline).enumerated() {
            for x in Sentences.split(String(line)) { s.append(x); l.append(i) }
        }
        sentences = s
        lines = l
        costs = s.map { TokenCount.estimate($0) + 1 }
        var g: [Range<Int>] = [], start = 0, size = 0
        for i in s.indices {
            if size + s[i].count > groupCharacters, i > start { g.append(start..<i); start = i; size = 0 }
            size += s[i].count
        }
        if start < s.count { g.append(start..<s.count) }
        groups = g
    }

    /// The chosen sentences in page order; "…" where some were left out between them.
    func text(of chosen: Set<Int>) -> String {
        var out = "", last: Int?
        for i in chosen.sorted() {
            if let p = last { out += i != p + 1 ? " … " : lines[i] == lines[p] ? " " : "\n" }
            out += sentences[i]
            last = i
        }
        return out
    }
}

// MARK: - What fits

public enum SourceReading {
    /// Tokens kept free for the reply to a search.
    public static func reply(context: Int) -> Int { min(1500, max(512, context / 4)) }

    /// Tokens left for sources after what's `used`, keeping the reply's.
    public static func room(context: Int, used: Int) -> Int { max(0, context - used - reply(context: context) - 48) }

    /// Tokens of sources worth giving: what there's room for, and what the model reads in
    /// about eight seconds (`pace` nil: a cloud model). Below a thousand answers get thin,
    /// so slow models get that much and take longer.
    public static func allowance(room: Int, pace: ModelPace?) -> Int {
        guard let pace else { return min(room, 6000) }
        return min(room, max(1000, min(5000, Int(min(pace.reads, 10_000) * 8))))
    }

    /// The sources as the model is shown them: "[1] Title — site", then the page. Whole
    /// when they fit in `tokens`; else the sentences that bear on the question, with a
    /// fair share for each page first. `picked`: a page's sentences (by index) a lighter
    /// model chose, which go first; none means it found nothing there.
    public static func block(_ pages: [SourcePage], question: String, tokens: Int, picked: [Int: [Int]] = [:]) -> String {
        pieces(pages, question: question, tokens: tokens, picked: picked).map(\.text).joined(separator: "\n\n")
    }

    /// The same, source by source: the number it's cited as and what the model is shown of it.
    public static func pieces(_ pages: [SourcePage], question: String, tokens: Int, picked: [Int: [Int]] = [:]) -> [(id: Int, text: String)] {
        let all = pages.map { (id: $0.id, text: header($0) + ($0.text ?? $0.snippet)) }
        if TokenCount.estimate(all.map(\.text).joined(separator: "\n\n")) <= tokens { return all }

        // as many pages as get something said about them
        var left = tokens
        var kept: [SourcePage] = []
        for p in pages {
            let h = TokenCount.estimate(header(p)) + 3
            if !kept.isEmpty, left - h < 50 * (kept.count + 1) { break }
            left -= h
            kept.append(p)
        }
        let texts = kept.map { p in PageText(picked[p.id]?.isEmpty == true && !p.snippet.isEmpty ? p.snippet : p.text ?? p.snippet) }
        var chosen = Array(repeating: Set<Int>(), count: kept.count)
        var cut: [Int: String] = [:]

        /// Adds a run of sentences as far as `most` allows; a run that only partly fits
        /// gives its best sentences.
        func add(_ run: [Int], _ k: Int, _ most: inout Int, _ worth: (Int) -> Double) {
            let new = run.filter { !chosen[k].contains($0) }
            let cost = new.reduce(0) { $0 + texts[k].costs[$1] }
            guard cost > most else { chosen[k].formUnion(new); most -= cost; return }
            for i in new.sorted(by: { worth($0) > worth($1) }) where texts[k].costs[i] <= most {
                chosen[k].insert(i)
                most -= texts[k].costs[i]
            }
        }

        let rank = Ranking(question: question, texts: texts)
        // a fair share each (a page that was read counts three times a bare snippet): what
        // the lighter model picked, or the page's best passage
        let picks = kept.indices.map { k in (picked[kept[k].id] ?? []).filter { texts[k].sentences.indices.contains($0) } }
        var weights = kept.reduce(0) { $0 + ($1.text == nil ? 1 : 3) }
        for (k, p) in kept.enumerated() {
            let weight = p.text == nil ? 1 : 3
            var share = left * weight / weights
            weights -= weight
            left -= share
            if !picks[k].isEmpty {
                for i in picks[k] { add([i], k, &share, { _ in 0 }) }   // the most useful first
            } else if let best = texts[k].groups.indices.max(by: { rank.groups[k][$0] < rank.groups[k][$1] }) {
                add(Array(texts[k].groups[best]), k, &share, { rank.sentence(k, $0) })
                if chosen[k].isEmpty, let i = texts[k].groups[best].first {
                    // not even one sentence fits: its start, as a page of its own
                    let start = TokenCount.head(texts[k].sentences[i], tokens: share)
                    if !start.isEmpty { cut[k] = start; share = 0 }
                }
            }
            left += share
        }
        for k in kept.indices { for i in picks[k] { add([i], k, &left, { _ in 0 }) } }
        // then the best of the rest, wherever it is. What a lighter model picked is most of
        // the answer already, and every sentence more is one more to read
        if picks.contains(where: { !$0.isEmpty }) { left -= tokens * 2 / 5 }
        var rest: [(k: Int, g: Int, score: Double)] = []
        for k in kept.indices where picked[kept[k].id]?.isEmpty != true {
            for g in texts[k].groups.indices where rank.groups[k][g] > rank.nothing {
                rest.append((k, g, rank.groups[k][g] * pow(0.96, Double(k))))
            }
        }
        for r in rest.sorted(by: { $0.score > $1.score }) where left > 20 {
            let run = Array(texts[r.k].groups[r.g])
            let cost = run.reduce(0) { $0 + (chosen[r.k].contains($1) ? 0 : texts[r.k].costs[$1]) }
            if cost <= left { chosen[r.k].formUnion(run); left -= cost }
        }
        return kept.indices.map { (id: kept[$0].id, text: header(kept[$0]) + (cut[$0] ?? texts[$0].text(of: chosen[$0]))) }
    }

    static func header(_ p: SourcePage) -> String {
        "[\(p.id)] \(p.title.prefix(110))\(p.site.isEmpty ? "" : " — \(p.site)")\n"
    }

    /// Whether a page is too long for its share, so choosing from it is worth the time.
    public static func isLong(_ text: String, share: Int) -> Bool {
        text.utf8.count > share * 2 && TokenCount.estimate(text) > share
    }

    /// Whether an error says the prompt was longer than the context.
    public static func isTooLong(_ error: Error) -> Bool {
        let s = error.localizedDescription.lowercased()
        return s.contains("context window") || s.contains("token context") || s.contains("context length")
    }

    // MARK: A tool's result

    /// A tool's result cut to `tokens`. A web page (`isPage`) keeps its title and address,
    /// the sentences that bear on the question and the first of its links; anything else
    /// keeps its start and says that it was cut.
    public static func result(_ text: String, isPage: Bool, question: String, tokens: Int, picked: [Int]? = nil) -> String {
        if TokenCount.estimate(text) <= tokens { return text }
        guard tokens >= 60 else { return "There is no room left in the context window for this. Answer from what you already have." }
        if isPage, let p = pageParts(text) {
            let links = p.links.isEmpty ? "" : "\n\nLinks:\n" + TokenCount.head(p.links, tokens: tokens / 4)
            let left = tokens - TokenCount.estimate(p.head) - (links.isEmpty ? 0 : TokenCount.estimate(links)) - 12
            if left > 40 {
                let page = SourcePage(id: 1, title: "", site: "", text: p.body)
                let found = block([page], question: question, tokens: left + 6, picked: picked.map { [1: $0] } ?? [:])
                return p.head + "\n\n" + found.dropFirst(header(page).count) + links
            }
        }
        return TokenCount.head(text, tokens: tokens - 14) + "\n…[the rest was too long to show]"
    }

    /// fetch_page's result: title and address, the page's text, and its links.
    public static func pageParts(_ text: String) -> (head: String, body: String, links: String)? {
        guard text.hasPrefix("Title:"), let gap = text.range(of: "\n\n") else { return nil }
        let rest = text[gap.upperBound...]
        let links = rest.range(of: "\n\nLinks:\n", options: .backwards)
        return (String(text[..<gap.lowerBound]), String(rest[..<(links?.lowerBound ?? rest.endIndex)]),
                links.map { String(rest[$0.upperBound...]) } ?? "")
    }

    /// The most a tool may give back: half of what's left, so that the next one finds
    /// room too, and never more than the model reads in reasonable time.
    public static func resultRoom(context: Int, used: Int, pace: ModelPace?) -> Int {
        allowance(room: room(context: context, used: used) / 2, pace: pace)
    }

    /// The messages with earlier turns' tool results cut short, oldest first, when they
    /// don't fit in `tokens`. What the last question set off stays as it is.
    public static func shorteningOldResults(_ messages: [Message], to tokens: Int) -> [Message] {
        var over = TokenCount.estimate(messages) - tokens
        guard over > 0, let last = messages.lastIndex(where: { $0.role == .user }) else { return messages }
        var out = messages
        for i in out.indices where i < last && over > 0 {
            for (k, part) in out[i].parts.enumerated() where over > 0 {
                guard case .toolResult(var r) = part else { continue }
                let before = TokenCount.estimate(r.content)
                guard before > 80 else { continue }
                r.content = TokenCount.head(r.content, tokens: 50) + " …"
                out[i].parts[k] = .toolResult(r)
                over -= before - TokenCount.estimate(r.content)
            }
        }
        return out
    }
}

// MARK: - Ranking

/// How well each passage of a few pages matches a question, by the words they share: rare
/// words count more, and a word in a long passage less.
struct Ranking {
    /// Per page, per group.
    let groups: [[Double]]
    /// What a passage that shares nothing with the question scores, at most.
    let nothing = 0.05
    private let want: [String: Double]
    private let texts: [PageText]

    init(question: String, texts: [PageText]) {
        let bags = texts.map { t in t.groups.map { g in Self.count(t.sentences[g].joined(separator: " ")) } }
        let all = bags.flatMap { $0 }
        let length = max(1, Double(all.reduce(0) { $0 + $1.values.reduce(0, +) }) / Double(max(1, all.count)))
        var want: [String: Double] = [:]
        for w in Set(Self.terms(question)) {
            let n = all.filter { $0[w] != nil }.count
            if n > 0 { want[w] = log(1 + Double(all.count) / Double(n)) }
        }
        groups = bags.map { page in
            page.enumerated().map { i, bag in
                let size = Double(bag.values.reduce(0, +)) / length
                let match = want.reduce(0.0) { s, w in
                    guard let n = bag[w.key].map(Double.init) else { return s }
                    return s + w.value * n * 2.2 / (n + 1.2 * (0.5 + 0.5 * size))
                }
                // a page says what it's about at the top
                return match * (i == 0 ? 1.15 : 1) + 0.04 / Double(i + 1)
            }
        }
        self.want = want
        self.texts = texts
    }

    func sentence(_ page: Int, _ i: Int) -> Double {
        Set(Self.terms(texts[page].sentences[i])).reduce(0) { $0 + (want[$1] ?? 0) } - Double(i) * 1e-6
    }

    private static func count(_ s: String) -> [String: Int] { terms(s).reduce(into: [:]) { $0[$1, default: 0] += 1 } }

    /// Stemmed words; pairs of characters where a language is written without spaces.
    static func terms(_ s: String) -> [String] {
        BookNotes.terms(s).flatMap { w -> [String] in
            guard w.unicodeScalars.contains(where: { (0x3040..<0xA4D0).contains($0.value) }) else { return [w] }
            let c = Array(w)
            return c.count < 3 ? [w] : (0..<(c.count - 1)).map { String(c[$0...($0 + 1)]) }
        }
    }
}

// MARK: - A lighter model reads

/// A small model picks the sentences of a page that bear on a question. It answers with
/// their numbers only, so it's quick and can't misquote.
public enum LightReading {
    public static let system = """
    You find the sentences of a web page that help answer a question. Reply with their numbers only, the most useful first, \
    at most 8, like: 4, 12, 13. If none of them help, reply: none
    """
    /// Enough for eight numbers.
    public static let replyTokens = 48

    /// Seconds a lighter model may spend reading for a question whose sources get `tokens`:
    /// about what the shorter prompt saves the chosen model (two fifths of it), and three more.
    public static func seconds(tokens: Int, pace: ModelPace) -> Double {
        min(15, 3 + Double(tokens) * 0.4 / max(1, pace.reads))
    }

    /// How much of a page (tokens) it can look at and answer for in `seconds`; nil when
    /// that's too little to be worth asking.
    public static func sheetTokens(seconds: Double, pace: ModelPace) -> Int? {
        let n = Int((seconds - 24 / max(1, pace.writes) - 0.5) * pace.reads * 0.7) - 120
        return n < 450 ? nil : min(1700, n)
    }

    /// The page's sentences to show it, by index: all, or the passages most likely to
    /// matter, `tokens` at most.
    public static func sheet(_ page: PageText, question: String, tokens: Int = 1700) -> [Int] {
        // each has its number in front
        if page.costs.reduce(0, { $0 + $1 + 4 }) <= tokens { return Array(page.sentences.indices) }
        let score = Ranking(question: question, texts: [page]).groups[0]
        var left = tokens, chosen: [Int] = []
        for g in page.groups.indices.sorted(by: { score[$0] > score[$1] }) {
            let cost = page.groups[g].reduce(0) { $0 + page.costs[$1] + 4 }
            guard cost <= left else { continue }
            chosen += page.groups[g]
            left -= cost
        }
        return chosen.sorted()
    }

    public static func prompt(_ page: PageText, title: String, question: String, sheet: [Int]) -> String {
        "Question: \(question)\n\nPage: \(title.prefix(110))\n"
            + Sentences.numbered(sheet.map { page.sentences[$0] })
            + "\n\nQuestion: \(question)\nNumbers of the sentences that help answer it:"
    }

    /// The sentences it named, by index in the page, best first. Empty when it says none
    /// help; nil when the reply isn't an answer at all.
    public static func picks(_ reply: String, sheet: [Int]) -> [Int]? {
        var text = reply
        if let end = text.range(of: "</think>", options: .backwards) { text = String(text[end.upperBound...]) }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // small models go on to explain themselves, with numbers of the page's in it
        if text.lowercased().hasPrefix("none") { return [] }
        text = String(text.prefix { !$0.isNewline })
        var out: [Int] = [], named = false
        for m in text.matches(of: #/(\d+)(?:\s*[-–]\s*(\d+))?/#) {
            guard let a = Int(m.1) else { continue }
            named = true
            let b = m.2.flatMap { Int($0) } ?? a
            for n in a...max(a, min(b, a + 7)) where sheet.indices.contains(n - 1) && !out.contains(sheet[n - 1]) { out.append(sheet[n - 1]) }
        }
        if !out.isEmpty { return Array(out.prefix(8)) }
        return !named && text.lowercased().contains("none") ? [] : nil
    }

    /// Which downloaded model can read for `main`: a small one (under a billion parameters
    /// they pick at random) that's much quicker, and fits
    /// next to it, or by itself while `main` isn't loaded (it's let go before that loads).
    public static func pick(_ all: [ModelSpec], for main: ModelSpec, mainLoaded: Bool, on device: DeviceSpec) -> Int? {
        let limit = Double(device.appMemoryLimitBytes) * 0.85
        let beside = mainLoaded ? ModelFit.ramNeeded(main) ?? .infinity : 0
        guard let slow = ModelFit.tokensPerSecond(main, on: device) else { return nil }
        let good = all.indices.filter { i in
            var m = all[i]
            m.contextTokens = 4096
            guard m.runtime == .gguf, let p = m.totalParams, (1.1e9...2.2e9).contains(p), let need = ModelFit.ramNeeded(m),
                  need + beside <= limit, let quick = ModelFit.tokensPerSecond(m, on: device) else { return false }
            return main.runtime == .flashMoE || quick >= slow * 2
        }
        return good.max { all[$0].totalParams ?? 0 < all[$1].totalParams ?? 0 }
    }
}
