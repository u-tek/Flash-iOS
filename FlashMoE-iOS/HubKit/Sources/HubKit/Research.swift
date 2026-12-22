/*
 * Research.swift — deep research in small steps, every claim with a receipt.
 *
 * Made for a model on the phone: each step is one short prompt that fits a small
 * context, and the whole job is a value that is saved after every step, so it can run
 * all night, stop when the phone gets hot or is unplugged, and carry on later. Cloud
 * models use the same steps with a larger budget.
 *
 * plan → search → read → take claims (each tied to a sentence on the page) → look
 * again where little was found → write each part from its claims → short answer.
 *
 * What makes it trustworthy isn't the model: a claim is kept only if its numbers and
 * names are in the sentence it points at (ClaimCheck), and a written sentence is kept
 * only if it cites claims that carry its numbers.
 */

import Foundation

// MARK: - The job

public struct ResearchJob: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case web, document }
    public enum Stage: String, Codable, Sendable { case planning, gathering, writing, done }

    public struct Topic: Codable, Hashable, Sendable, Identifiable {
        public var id: Int
        public var question: String
        /// Searches still to do.
        public var searches: [String]
        public var written: String?
        public init(id: Int, question: String, searches: [String]) { self.id = id; self.question = question; self.searches = searches }
    }

    public struct Page: Codable, Hashable, Sendable, Identifiable {
        public var id: Int
        public var topic: Int
        public var title: String
        public var url: String
        public var snippet: String
        /// Other topics whose searches found this page too.
        public var alsoFor: [Int] = []
        public var opened = false
        public var failed = false
        /// Parts of the page still to be read, as sentences. Emptied as they're read.
        public var parts: [[String]] = []
        public init(id: Int, topic: Int, title: String, url: String, snippet: String = "") {
            self.id = id; self.topic = topic; self.title = title; self.url = url; self.snippet = snippet
        }
        public var site: String { URL(string: url)?.host?.replacingOccurrences(of: "www.", with: "") ?? title }
    }

    public struct Claim: Codable, Hashable, Sendable, Identifiable {
        public var id: Int
        public var topic: Int
        public var text: String
        /// The page's own words.
        public var quote: String
        public var page: Int
        /// Other pages that say the same.
        public var alsoOn: [Int] = []
        public init(id: Int, topic: Int, text: String, quote: String, page: Int, alsoOn: [Int] = []) {
            self.id = id; self.topic = topic; self.text = text; self.quote = quote; self.page = page; self.alsoOn = alsoOn
        }
    }

    public var id: UUID
    public var kind: Kind
    public var question: String
    public var created: Date
    public var stage: Stage = .planning
    public var topics: [Topic] = []
    public var pages: [Page] = []
    public var claims: [Claim] = []
    /// Claims thrown out because their page didn't back them.
    public var rejected = 0
    public var round = 1
    public var answer: String?
    public var finished: Date?
    /// Failures in a row at the current step.
    public var failures = 0
    public var lastError: String?
    /// Seconds of work so far, for the estimate of what's left.
    public var seconds: Double = 0
    public var model: String = ""

    public init(id: UUID = UUID(), question: String, created: Date = Date()) {
        self.id = id; self.kind = .web; self.question = question; self.created = created
    }

    /// A book or long document to read through: one topic for each part of it.
    public init(id: UUID = UUID(), document title: String, text: String, budget: ResearchBudget, created: Date = Date()) {
        self.id = id; self.kind = .document; self.question = title; self.created = created
        let parts = ResearchText.parts(text, characters: budget.partCharacters)
        let perTopic = 12
        for start in stride(from: 0, to: parts.count, by: perTopic) {
            let n = topics.count + 1
            topics.append(Topic(id: n, question: "Part \(n)", searches: []))
            var page = Page(id: n, topic: n, title: "\(title), part \(n)", url: "document://\(n)")
            page.opened = true
            page.parts = Array(parts[start..<min(parts.count, start + perTopic)])
            pages.append(page)
        }
        stage = .gathering
        round = budget.rounds       // nothing to look for elsewhere
    }

    public var isDone: Bool { stage == .done }
    public func page(_ id: Int) -> Page? { pages.first { $0.id == id } }
    public func claim(_ id: Int) -> Claim? { claims.first { $0.id == id } }
    public var pagesRead: Int { pages.filter { $0.opened && !$0.failed && $0.parts.isEmpty }.count }
}

public struct ResearchBudget: Codable, Hashable, Sendable {
    public var topics: Int
    public var pagesPerSearch: Int
    public var partsPerPage: Int
    /// Page text per prompt.
    public var partCharacters: Int
    public var rounds: Int
    public var claimsPerPart: Int

    public init(topics: Int, pagesPerSearch: Int, partsPerPage: Int, partCharacters: Int, rounds: Int, claimsPerPart: Int) {
        self.topics = topics; self.pagesPerSearch = pagesPerSearch; self.partsPerPage = partsPerPage
        self.partCharacters = partCharacters; self.rounds = rounds; self.claimsPerPart = claimsPerPart
    }

    /// A night on a small model with a 4,096-token context.
    public static let night = ResearchBudget(topics: 6, pagesPerSearch: 6, partsPerPage: 3, partCharacters: 4_500, rounds: 2, claimsPerPart: 5)
    /// The same, for a model so slow that a night is only a few dozen prompts.
    public static let slowNight = ResearchBudget(topics: 3, pagesPerSearch: 3, partsPerPage: 1, partCharacters: 2_400, rounds: 1, claimsPerPart: 4)
    /// While the user waits, on a cloud model.
    public static let cloud = ResearchBudget(topics: 5, pagesPerSearch: 5, partsPerPage: 2, partCharacters: 16_000, rounds: 2, claimsPerPart: 10)

    /// Prompts a web job takes at most.
    public var prompts: Int { 1 + topics * pagesPerSearch * partsPerPage + (rounds - 1) * 2 * pagesPerSearch * partsPerPage + topics + 1 }
}

public struct ResearchHit: Hashable, Sendable {
    public var title: String, url: String, snippet: String
    public init(title: String, url: String, snippet: String) { self.title = title; self.url = url; self.snippet = snippet }
}

/// What a job needs from the app.
public struct ResearchTools: Sendable {
    /// One short prompt to the model: (system, prompt, max tokens) → its visible reply.
    public var ask: @Sendable (String, String, Int) async throws -> String
    public var search: @Sendable (String) async throws -> [ResearchHit]
    /// A page's readable text.
    public var read: @Sendable (String) async throws -> String

    public init(ask: @escaping @Sendable (String, String, Int) async throws -> String,
                search: @escaping @Sendable (String) async throws -> [ResearchHit],
                read: @escaping @Sendable (String) async throws -> String) {
        self.ask = ask; self.search = search; self.read = read
    }
}

// MARK: - Steps

public enum Research {
    public enum Step: Hashable, Sendable {
        case plan
        case search(topic: Int)
        case open(page: Int)
        case take(page: Int)
        case lookAgain
        case write(topic: Int)
        case answer
        case finished
    }

    /// What to do next; everything needed to know is in the job.
    public static func next(_ job: ResearchJob, _ budget: ResearchBudget) -> Step {
        switch job.stage {
        case .planning: return .plan
        case .gathering:
            // all searches first, so a page knows every question it was found for; then
            // finish a page before opening another, so little text is held
            if let t = job.topics.first(where: { !$0.searches.isEmpty }) { return .search(topic: t.id) }
            if let p = job.pages.first(where: { $0.opened && !$0.parts.isEmpty }) { return .take(page: p.id) }
            if let p = job.pages.first(where: { !$0.opened }) { return .open(page: p.id) }
            return job.round < budget.rounds ? .lookAgain : .write(topic: job.topics.first?.id ?? 0)
        case .writing:
            if let t = job.topics.first(where: { $0.written == nil }) { return .write(topic: t.id) }
            return .answer
        case .done: return .finished
        }
    }

    /// Does one step. Throws what the model or the network threw, with the job unchanged,
    /// so the caller can wait and try again, or `skip` the step.
    public static func advance(_ job: ResearchJob, budget: ResearchBudget, tools: ResearchTools) async throws -> ResearchJob {
        var j = job
        let started = Date()
        switch next(job, budget) {
        case .plan: try await plan(&j, budget, tools)
        case .search(let t): try await search(&j, t, budget, tools)
        case .open(let p): try await open(&j, p, budget, tools)
        case .take(let p): try await take(&j, p, budget, tools)
        case .lookAgain: try await lookAgain(&j, budget, tools)
        case .write(let t): try await write(&j, t, tools)
        case .answer: try await answer(&j, tools)
        case .finished: break
        }
        j.failures = 0
        j.lastError = nil
        j.seconds += Date().timeIntervalSince(started)
        return j
    }

    /// Gives up on the current step (a page that won't open, a search that keeps failing).
    public static func skip(_ job: inout ResearchJob, _ budget: ResearchBudget) {
        job.failures = 0
        switch next(job, budget) {
        case .plan:
            job.topics = [.init(id: 1, question: job.question, searches: [job.question])]
            job.stage = .gathering
        case .search(let t): job.edit(t) { $0.searches.removeFirst() }
        case .open(let p): job.editPage(p) { $0.opened = true; $0.failed = true }
        case .take(let p): job.editPage(p) { $0.parts.removeFirst() }
        case .lookAgain: job.round += 1
        case .write(let t):
            job.stage = .writing
            let list = plainList(job.claims.filter { $0.topic == t })
            job.edit(t) { $0.written = list }
        case .answer: job.finish(answer: "")
        case .finished: break
        }
    }

    // MARK: Plan

    static func plan(_ job: inout ResearchJob, _ budget: ResearchBudget, _ tools: ResearchTools) async throws {
        let reply = try await tools.ask(
            "You plan research. Reply with lines only, no introduction.",
            """
            Split this into \(max(2, budget.topics - 2)) to \(budget.topics) smaller questions that together answer it. \
            One per line, each followed by a | and a short web search for it.
            Example: How much does it cost to run? | heat pump running cost per year

            Question: \(job.question)
            """, 400)
        job.topics = topics(from: reply, limit: budget.topics)
        if job.topics.isEmpty { job.topics = [.init(id: 1, question: job.question, searches: [job.question])] }
        job.stage = .gathering
    }

    static func topics(from reply: String, limit: Int) -> [ResearchJob.Topic] {
        var out: [ResearchJob.Topic] = []
        for line in reply.split(whereSeparator: \.isNewline) where out.count < limit {
            let bits = line.split(separator: "|", maxSplits: 1).map { tidy(String($0)) }
            guard let q = bits.first, q.count > 8, !q.hasSuffix(":") else { continue }
            let s = bits.count > 1 && bits[1].count > 2 ? bits[1] : q
            guard !out.contains(where: { $0.question.lowercased() == q.lowercased() }) else { continue }
            out.append(.init(id: out.count + 1, question: q, searches: [s]))
        }
        return out
    }

    // MARK: Gather

    static func search(_ job: inout ResearchJob, _ topic: Int, _ budget: ResearchBudget, _ tools: ResearchTools) async throws {
        guard let t = job.topics.first(where: { $0.id == topic }), let query = t.searches.first else { return }
        let hits = try await tools.search(query)
        var known = Set(job.pages.map { address($0.url) })
        var perSite: [String: Int] = [:]
        var added = 0
        for h in hits where added < budget.pagesPerSearch {
            guard known.insert(address(h.url)).inserted else {
                if let i = job.pages.firstIndex(where: { address($0.url) == address(h.url) }),
                   job.pages[i].topic != topic, !job.pages[i].alsoFor.contains(topic) { job.pages[i].alsoFor.append(topic) }
                continue
            }
            let page = ResearchJob.Page(id: (job.pages.map(\.id).max() ?? 0) + 1, topic: topic, title: h.title, url: h.url, snippet: h.snippet)
            // two pages from one site are rarely two opinions
            guard perSite[page.site, default: 0] < 2 else { continue }
            perSite[page.site, default: 0] += 1
            job.pages.append(page)
            added += 1
        }
        job.edit(topic) { $0.searches.removeFirst() }
    }

    static func open(_ job: inout ResearchJob, _ id: Int, _ budget: ResearchBudget, _ tools: ResearchTools) async throws {
        guard let page = job.page(id) else { return }
        let text = try await tools.read(page.url)
        let about = job.question + " " + job.questions(of: page).joined(separator: " ")
        let parts = ResearchText.best(ResearchText.parts(text, characters: budget.partCharacters), for: about, count: budget.partsPerPage)
        job.editPage(id) { $0.opened = true; $0.failed = parts.isEmpty; $0.parts = parts }
    }

    static func take(_ job: inout ResearchJob, _ id: Int, _ budget: ResearchBudget, _ tools: ResearchTools) async throws {
        guard let page = job.page(id), let part = page.parts.first else { return }
        let ask = job.kind == .document
            ? "List the \(budget.claimsPerPart) most important points in it"
            : "List up to \(budget.claimsPerPart) facts in it that help answer: \(job.questions(of: page).joined(separator: " "))"
        let reply = try await tools.ask(
            "You take facts from a page. Use only what the page says. Never add numbers or names that aren't in the sentence you point to.",
            """
            The page “\(page.title)”, sentence by sentence:
            \(Sentences.numbered(part))

            \(ask)
            One per line: the sentence's number in brackets, then the fact in your own words as a full sentence.
            Example: [4] The bridge opened in 1932.
            If nothing on the page helps, reply NONE.
            """, 90 * budget.claimsPerPart)
        for (numbers, text) in claims(from: reply) {
            guard let quote = backing(text, numbers, part, title: page.title) else { job.rejected += 1; continue }
            job.add(text, quote: quote, page: page.id, topic: job.topic(for: text, page))
        }
        job.editPage(id) { $0.parts.removeFirst() }
    }

    /// Lines like "[4] The bridge opened in 1932." or "[4, 5] …".
    static func claims(from reply: String) -> [(numbers: [Int], text: String)] {
        var out: [([Int], String)] = []
        for line in reply.split(whereSeparator: \.isNewline) {
            var s = Substring(line.drop { $0.isWhitespace || "-*•".contains($0) })
            var numbers: [Int] = []
            while s.first == "[", let close = s.firstIndex(of: "]") {
                let inside = s[s.index(after: s.startIndex)..<close]
                let n = inside.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
                if n.isEmpty { break }
                numbers += n
                s = s[s.index(after: close)...].drop { $0.isWhitespace || ",:-–".contains($0) }
            }
            let text = tidy(String(s))
            if !numbers.isEmpty, text.count >= 12 { out.append((Array(numbers.prefix(3)), text)) }
        }
        return out
    }

    /// The sentence that backs a claim: the one the model pointed to, or a neighbour
    /// when it was one off. Nil if none does.
    static func backing(_ claim: String, _ numbers: [Int], _ part: [String], title: String) -> String? {
        let valid = numbers.filter { (1...max(1, part.count)).contains($0) }.map { $0 - 1 }
        guard let first = valid.first, first < part.count else { return nil }
        func check(_ range: [Int]) -> String? {
            let quote = range.map { part[$0] }.joined(separator: " ")
            let before = range.first! > 0 ? part[range.first! - 1] : ""
            return ClaimCheck.check(claim, quote: quote, context: title + " " + before).isBacked ? quote : nil
        }
        if let q = check(Array(Set(valid)).sorted()) { return q }
        for near in [first, first + 1, first - 1] where part.indices.contains(near) {
            if let q = check([near]) { return q }
        }
        return first + 1 < part.count ? check([first, first + 1]) : nil
    }

    // MARK: Look again

    static func lookAgain(_ job: inout ResearchJob, _ budget: ResearchBudget, _ tools: ResearchTools) async throws {
        let thin = job.topics.filter { t in Set(job.claims.filter { $0.topic == t.id }.map { job.page($0.page)?.site ?? "" }).count < 2 }.prefix(2)
        for t in thin {
            let reply = try await tools.ask(
                "You write web searches. Reply with one search on one line, nothing else.",
                "A search for “\(t.question)” found too little. Write a different one that might find more. The bigger question: \(job.question)", 60)
            let s = tidy(reply.split(whereSeparator: \.isNewline).first.map(String.init) ?? "")
            if s.count > 2 { job.edit(t.id) { $0.searches = [String(s.prefix(160))] } }
        }
        job.round += 1
    }

    // MARK: Write

    static func write(_ job: inout ResearchJob, _ topic: Int, _ tools: ResearchTools) async throws {
        job.stage = .writing
        guard let t = job.topics.first(where: { $0.id == topic }) else { return }
        var pool = job.claims.filter { $0.topic == topic }
        if pool.count < 3, job.kind == .web {
            // little of its own: borrow from the pages its searches found, unused claims first
            let used = Set(job.topics.flatMap { citations(in: $0.written ?? "") })
            let shared = job.claims.filter { c in c.topic != topic && job.page(c.page).map { $0.topic == topic || $0.alsoFor.contains(topic) } ?? false }
            pool += shared.filter { !used.contains($0.id) }
            if pool.count < 3 { pool += shared.filter { used.contains($0.id) && job.closeness($0.text, t.question) > 0 } }
        }
        let mine = Array(pool.sorted { $0.alsoOn.count > $1.alsoOn.count }.prefix(24)).sorted { $0.id < $1.id }
        guard !mine.isEmpty else { job.edit(topic) { $0.written = "" }; return }
        if mine.count < 3 { let list = plainList(mine); job.edit(topic) { $0.written = list }; return }
        let reply = try await tools.ask(
            "You write clear reports from facts. Use only the facts given and cite each one you use by its number, like [7]. No headings.",
            """
            \(facts(mine, job))

            Using only these facts, write 1 to 3 short paragraphs on: \(t.question)
            Start with the main point in one short sentence. Put the fact's number after each sentence. If facts disagree, say so.
            """, 450)
        let kept = checked(reply, mine)
        let written = kept.isEmpty ? plainList(mine) : kept
        job.edit(topic) { $0.written = written }
    }

    static func answer(_ job: inout ResearchJob, _ tools: ResearchTools) async throws {
        guard !job.claims.isEmpty else { job.finish(answer: ""); return }
        // the claims the parts used, best-supported first
        let used = job.topics.flatMap { citations(in: $0.written ?? "") }
        var seen = Set<Int>()
        let list = used.filter { seen.insert($0).inserted }.compactMap { job.claim($0) }
            .sorted { $0.alsoOn.count > $1.alsoOn.count }.prefix(20).sorted { $0.id < $1.id }
        let task = job.kind == .document
            ? "Using only these facts, say in 2 or 3 sentences what this document is about and what it concludes."
            : "Using only these facts, answer in 2 or 3 sentences: \(job.question)"
        let reply = try await tools.ask(
            "You give short, direct answers from facts. Use only the facts given and cite each one you use by its number, like [7].",
            "\(facts(Array(list), job))\n\n\(task)\nStart with the answer itself.", 220)
        job.finish(answer: checked(reply, job.claims))
    }

    private static func facts(_ claims: [ResearchJob.Claim], _ job: ResearchJob) -> String {
        "Facts:\n" + claims.map { "[\($0.id)] \($0.text) (\(job.page($0.page)?.site ?? "")\($0.alsoOn.isEmpty ? "" : ", and \($0.alsoOn.count) more"))" }.joined(separator: "\n")
    }

    static func plainList(_ claims: [ResearchJob.Claim]) -> String {
        claims.map { "- \($0.text) [\($0.id)]" }.joined(separator: "\n")
    }

    /// Keeps the written sentences whose citations exist and carry their numbers.
    static func checked(_ text: String, _ claims: [ResearchJob.Claim]) -> String {
        let byId = Dictionary(claims.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var paragraphs: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            // citations stand after the full stop as often as before it: keep them with their sentence
            let glued = String(line).replacingOccurrences(of: #"([.!?])\s*((?:\[\d+(?:,\s*\d+)*\]\s*)+)"#, with: " $2$1 ", options: .regularExpression)
            var kept: [String] = []
            for s in Sentences.split(glued, maxLength: 1_000) {
                let ids = citations(in: s)
                let cited = ids.compactMap { byId[$0] }
                let bare = s.replacingOccurrences(of: #"\s*\[\d+(?:,\s*\d+)*\]"#, with: "", options: .regularExpression)
                guard !cited.isEmpty, cited.count == ids.count else { continue }
                let have = cited.map { $0.quote + " " + $0.text }.joined(separator: " ")
                if case .missing(let what) = ClaimCheck.check(bare, quote: have), what.contains(where: { $0.contains(where: \.isNumber) }) { continue }
                kept.append(tidy(bare, keepStart: true).replacingOccurrences(of: #"\s+([.!?,;:])"#, with: "$1", options: .regularExpression)
                            + ids.map { "[\($0)]" }.joined())
            }
            if !kept.isEmpty { paragraphs.append(kept.joined(separator: " ")) }
        }
        return paragraphs.joined(separator: "\n\n")
    }

    /// The claim numbers cited in some text, in order.
    public static func citations(in s: String) -> [Int] {
        guard let re = try? NSRegularExpression(pattern: #"\[(\d+(?:,\s*\d+)*)\]"#) else { return [] }
        let ns = s as NSString
        var out: [Int] = []
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            for n in ns.substring(with: m.range(at: 1)).split(whereSeparator: { !$0.isNumber }).compactMap({ Int($0) }) where !out.contains(n) { out.append(n) }
        }
        return out
    }

    // MARK: Bits

    static func address(_ url: String) -> String {
        var u = url.lowercased()
        for p in ["https://", "http://", "www.", "m."] where u.hasPrefix(p) { u.removeFirst(p.count) }
        if let q = u.firstIndex(of: "#") { u = String(u[..<q]) }
        while u.hasSuffix("/") { u.removeLast() }
        return u
    }

    /// Drops list marks, quotes and bold around a line.
    static func tidy(_ s: String, keepStart: Bool = false) -> String {
        var t = s.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
        if !keepStart { t = t.replacingOccurrences(of: #"^(?:[-*•]|\d{1,2}[.)])\s+"#, with: "", options: .regularExpression) }
        return t.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”` "))
    }

    // MARK: Progress

    /// 0…1. Reading is most of the work, so it is most of the bar.
    public static func progress(_ job: ResearchJob, _ budget: ResearchBudget) -> Double {
        switch job.stage {
        case .planning: return 0
        case .gathering:
            let searches = Double(job.topics.reduce(0) { $0 + $1.searches.count })
            let waiting = Double(job.pages.filter { !$0.opened }.count) + searches * Double(budget.pagesPerSearch)
            let parts = job.kind == .document ? 12.0 : Double(budget.partsPerPage)
            let left = waiting * parts + Double(job.pages.reduce(0) { $0 + $1.parts.count })
            let done = Double(job.pages.filter(\.opened).count) * parts - Double(job.pages.reduce(0) { $0 + $1.parts.count })
            return 0.02 + 0.83 * max(0, done) / max(1, max(0, done) + left)
        case .writing:
            return 0.85 + 0.14 * Double(job.topics.filter { $0.written != nil }.count) / Double(job.topics.count + 1)
        case .done: return 1
        }
    }

    public static func status(_ job: ResearchJob, _ budget: ResearchBudget) -> String {
        switch next(job, budget) {
        case .plan: return "Planning"
        case .search(let t): return "Searching: \(job.topics.first { $0.id == t }?.searches.first ?? "")"
        case .open(let p), .take(let p):
            guard let page = job.page(p) else { return "Reading" }
            return job.kind == .document ? "Reading \(page.title)" : "Reading \(page.site)"
        case .lookAgain: return "Looking for what's missing"
        case .write: return "Writing"
        case .answer: return "Finishing"
        case .finished: return "Done"
        }
    }
}

// MARK: - Changing a job

extension ResearchJob {
    /// The questions a page was found for.
    func questions(of page: Page) -> [String] {
        let q = ([page.topic] + page.alsoFor).compactMap { id in topics.first { $0.id == id }?.question }
        return q.isEmpty ? [question] : Array(q.prefix(3))
    }

    /// How many of a question's words a claim shares.
    func closeness(_ text: String, _ question: String) -> Int {
        let words = Set(ClaimCheck.tokens(text)).subtracting(ClaimCheck.stopWords)
        return Set(ClaimCheck.tokens(question)).subtracting(ClaimCheck.stopWords)
            .filter { w in words.contains(where: { $0 == w || ClaimCheck.sameStem($0, w) }) }.count
    }

    /// The topic a claim belongs to: the closest question its page was found for, or,
    /// between equals, the one with least so far.
    func topic(for text: String, _ page: Page) -> Int {
        let options = [page.topic] + page.alsoFor
        guard options.count > 1 else { return page.topic }
        return options.max { a, b in
            let qa = topics.first { $0.id == a }?.question ?? "", qb = topics.first { $0.id == b }?.question ?? ""
            let ca = closeness(text, qa), cb = closeness(text, qb)
            if ca != cb { return ca < cb }
            return claims.filter { $0.topic == a }.count > claims.filter { $0.topic == b }.count
        } ?? page.topic
    }

    mutating func edit(_ topic: Int, _ f: (inout Topic) -> Void) {
        if let i = topics.firstIndex(where: { $0.id == topic }) { f(&topics[i]) }
    }

    mutating func editPage(_ id: Int, _ f: (inout Page) -> Void) {
        if let i = pages.firstIndex(where: { $0.id == id }) { f(&pages[i]) }
    }

    mutating func finish(answer: String) {
        self.answer = answer
        stage = .done
        finished = Date()
        for i in pages.indices { pages[i].parts = [] }
    }

    /// Adds a claim, or notes that another page says the same as one it has.
    mutating func add(_ text: String, quote: String, page: Int, topic: Int) {
        let words = Set(ClaimCheck.tokens(text)).subtracting(ClaimCheck.stopWords)
        let numbers = Set(ClaimCheck.numbers(in: text))
        for i in claims.indices {
            let other = Set(ClaimCheck.tokens(claims[i].text)).subtracting(ClaimCheck.stopWords)
            let same = Double(words.intersection(other).count) / Double(max(1, words.union(other).count))
            guard same >= 0.6, numbers == Set(ClaimCheck.numbers(in: claims[i].text)) else { continue }
            if claims[i].page != page, !claims[i].alsoOn.contains(page) { claims[i].alsoOn.append(page) }
            return
        }
        claims.append(Claim(id: (claims.last?.id ?? 0) + 1, topic: topic, text: text, quote: quote, page: page))
    }
}

// MARK: - The report

extension ResearchJob {
    /// Pages the report cites, in the order it cites them: the numbers readers see.
    public var sources: [Page] {
        var seen = Set<Int>(), out: [Page] = []
        for text in [answer ?? ""] + topics.map({ $0.written ?? "" }) {
            for id in Research.citations(in: text) {
                guard let c = claim(id), let p = page(c.page), seen.insert(p.id).inserted else { continue }
                out.append(p)
            }
        }
        return out
    }

    /// The report as Markdown, citing sources as [1], [2] with a list at the end.
    public var markdown: String {
        let list = sources
        let number = Dictionary(uniqueKeysWithValues: list.enumerated().map { ($0.element.id, $0.offset + 1) })
        func cite(_ s: String) -> String {
            var out = s
            for id in Set(Research.citations(in: s)) {
                let n = claim(id).flatMap { number[$0.page] }.map { "‹\($0)›" } ?? ""
                out = out.replacingOccurrences(of: "[\(id)]", with: n)
            }
            return out.replacingOccurrences(of: #"(‹\d+›)\1+"#, with: "$1", options: .regularExpression)
                .replacingOccurrences(of: "‹", with: "[").replacingOccurrences(of: "›", with: "]")
        }
        var out = "# \(question)\n"
        if let a = answer, !a.isEmpty { out += "\n\(cite(a))\n" }
        for t in topics where !(t.written ?? "").isEmpty { out += "\n## \(t.question)\n\n\(cite(t.written!))\n" }
        if claims.isEmpty { out += "\nNothing it read backed up an answer.\n" }
        if kind == .web, !list.isEmpty {
            out += "\n## Sources\n\n" + list.enumerated().map { "\($0.offset + 1). [\($0.element.title)](\($0.element.url))" }.joined(separator: "\n") + "\n"
        }
        return out
    }
}

// MARK: - Page text

public enum ResearchText {
    /// Text cut into parts of whole sentences, each about `characters` long.
    public static func parts(_ text: String, characters: Int) -> [[String]] {
        var out: [[String]] = [], current: [String] = [], size = 0
        for s in Sentences.split(text) {
            if size + s.count > characters, !current.isEmpty { out.append(current); current = []; size = 0 }
            current.append(s)
            size += s.count + 6
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// The parts that share most words with the question, in page order.
    public static func best(_ parts: [[String]], for question: String, count: Int) -> [[String]] {
        guard parts.count > count else { return parts }
        let want = Set(ClaimCheck.tokens(question)).subtracting(ClaimCheck.stopWords)
        let bags = parts.map { Set(ClaimCheck.tokens($0.joined(separator: " "))) }
        // a word that's in every part says nothing about which to read
        let weight = Dictionary(uniqueKeysWithValues: want.map { w in
            (w, log(1 + Double(parts.count) / Double(1 + bags.filter { b in b.contains(w) }.count)))
        })
        let score = bags.enumerated().map { i, b in want.reduce(0.0) { $0 + (b.contains($1) ? weight[$1]! : 0) } - Double(i) * 0.001 }
        return score.indices.sorted { score[$0] > score[$1] }.prefix(count).sorted().map { parts[$0] }
    }
}
