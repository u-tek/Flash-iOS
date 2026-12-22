// BookNotes — reads a long document ahead of time. A phone can't hold a whole book in its
// model's memory, so it reads part by part, writes a note on each, and keeps the text. A
// question then gets the overview, the notes that fit and the passages that match, with
// their pages: seconds of reading instead of hours.

import Foundation

public struct BookNotes: Codable, Hashable, Sendable {
    public struct Part: Codable, Hashable, Sendable {
        public var text: String
        /// Pages it covers, counted from 1.
        public var from: Int
        public var to: Int
        public var note: String?
    }

    public var title: String
    public var pages: Int
    /// False for a file without pages (a text file): its parts are counted instead.
    public var hasPages: Bool
    public var parts: [Part]
    public var overview: String?
    /// How many parts couldn't be read; their text can still be searched.
    public var skipped = 0

    public var isDone: Bool { overview != nil }
    public var progress: Double { isDone ? 1 : Double(parts.filter { $0.note != nil }.count) / Double(parts.count + 1) }
    /// The page it has got to.
    public var page: Int { parts.first { $0.note == nil }?.from ?? pages }

    /// Splits a document into parts of about `size` characters, ending on a paragraph or a
    /// sentence where there is one.
    public init(title: String, pages text: [String], hasPages: Bool = true, size: Int = 6000) {
        self.title = title
        self.hasPages = hasPages
        pages = text.count
        parts = []
        var now = "", from = 1
        func close(_ page: Int) {
            let t = now.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.count > 40 { parts.append(Part(text: t, from: from, to: page)) }
            now = ""
        }
        for (i, p) in text.enumerated() {
            for para in Self.paragraphs(p, longest: size) {
                if !now.isEmpty, now.count + para.count > size { close(i + 1); from = i + 1 }
                if now.isEmpty { from = i + 1 }
                now += para + "\n\n"
            }
        }
        close(max(1, text.count))
    }

    static func paragraphs(_ page: String, longest: Int) -> [String] {
        page.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n\n").flatMap { p -> [String] in
            let t = p.trimmingCharacters(in: .whitespacesAndNewlines)
            guard t.count > longest else { return t.isEmpty ? [] : [t] }
            // no blank lines on this page: cut at the last sentence that fits
            var out: [String] = [], rest = Substring(t)
            while rest.count > longest {
                let head = rest.prefix(longest)
                let cut = head.lastIndex { ".!?\n".contains($0) }.map { head.index(after: $0) } ?? head.endIndex
                out.append(rest[..<cut].trimmingCharacters(in: .whitespacesAndNewlines))
                rest = rest[cut...]
            }
            out.append(rest.trimmingCharacters(in: .whitespacesAndNewlines))
            return out.filter { !$0.isEmpty }
        }
    }

    // MARK: Reading

    /// Does the next small piece: one part's note, or the overview at the end.
    public static func advance(_ b: BookNotes, ask: @Sendable (_ system: String, _ prompt: String, _ maxTokens: Int) async throws -> String) async throws -> BookNotes {
        var b = b
        if let i = b.parts.firstIndex(where: { $0.note == nil }) {
            let p = b.parts[i]
            let note = try await ask(
                "You take notes on a document as you read it. Say what this part tells the reader in two to four short sentences. Keep names, dates, numbers and warnings exactly. Don't say \"this part\" or \"the text\". Only what's written here.",
                "\(b.title), \(b.pagesLabel(p)):\n\n\(p.text)", 180)
            b.parts[i].note = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1200))
        } else if b.overview == nil {
            // every note gets the same share, so the end counts as much as the start
            let share = max(120, 12_000 / max(1, b.parts.count))
            let notes = b.parts.compactMap { p in p.note.flatMap { $0.isEmpty ? nil : "\(b.pagesLabel(p)): \($0.prefix(share))" } }
            let o = try await ask(
                "You sum up a document from the notes on it. Say what it is and what it covers, in order, in at most eight short sentences. Only what the notes say.",
                "Notes on \(b.title):\n\n\(notes.joined(separator: "\n").prefix(14_000))", 320)
            b.overview = o.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return b
    }

    /// Gives up on the piece that keeps failing.
    public mutating func skip() {
        if let i = parts.firstIndex(where: { $0.note == nil }) { parts[i].note = ""; skipped += 1 }
        else if overview == nil { overview = "" }
    }

    /// All of its text, characters.
    public var length: Int { parts.reduce(0) { $0 + $1.text.count } }

    /// Seconds a model needs to read it all.
    public func seconds(at pace: ModelPace) -> Double {
        guard pace.reads > 0, pace.writes > 0 else { return .infinity }
        let left = parts.filter { $0.note == nil }
        return left.reduce(0) { $0 + (Double($1.text.count) / 4 + 110) / pace.reads + 90 / pace.writes } + (3500 / pace.reads + 200 / pace.writes)
    }

    func pagesLabel(_ p: Part) -> String {
        guard hasPages else { return "part \((parts.firstIndex { $0.text == p.text } ?? 0) + 1)" }
        return p.from == p.to ? "page \(p.from)" : "pages \(p.from) to \(p.to)"
    }

    // MARK: Answering

    /// What to put in front of the model for a question, within `limit` characters. Works
    /// before the reading is finished too: the text can be searched from the start.
    /// `brief`: only the passages, for a later question in a chat that has the rest.
    public func context(for question: String, limit: Int = 9000, brief: Bool = false) -> String {
        var out = brief ? "From \(title):" : "Document: \(title)" + (hasPages ? ", \(pages) pages." : ".")
        if !brief, let o = overview, !o.isEmpty { out += "\n\nOverview: \(o)" }
        let words = Self.terms(question)
        // how telling each word is: one that's in every part says nothing about where to look
        let bags = parts.map { Self.counts($0.text + " " + ($0.note ?? "") + " " + ($0.note ?? "")) }
        var weight: [String: Double] = [:]
        for w in Set(words) {
            let n = bags.filter { $0[w] != nil }.count
            weight[w] = n == 0 ? 0 : log(1 + Double(parts.count) / Double(n))
        }
        func score(_ bag: [String: Int]) -> Double {
            weight.reduce(0) { s, kv in s + kv.value * (bag[kv.key].map { Double($0) / (Double($0) + 1.5) } ?? 0) }
        }
        let ranked = parts.indices.map { ($0, score(bags[$0])) }.filter { $0.1 > 0 }.sorted { ($0.1, -$0.0) > ($1.1, -$1.0) }
        // the passages themselves first: they're what an answer can quote
        var passages: [(Int, String)] = []
        var left = brief ? limit - 60 : Int(Double(limit) * 0.65)
        for (i, _) in ranked.prefix(6) where left > 200 {
            let paras = Self.paragraphs(parts[i].text, longest: 1200)
            let best = paras.indices.map { ($0, score(Self.counts(paras[$0]))) }.filter { $0.1 > 0 }.sorted { ($0.1, -$0.0) > ($1.1, -$1.0) }.prefix(2)
            for k in best.map(\.0).sorted() where paras[k].count <= left {
                passages.append((i, paras[k]))
                left -= paras[k].count + 20
            }
        }
        if !passages.isEmpty {
            out += "\n\nPassages:" + passages.sorted { $0.0 < $1.0 }.map { "\n[\(pagesLabel(parts[$0.0]))] \($0.1)" }.joined()
        }
        if brief { return passages.isEmpty ? "" : String(out.prefix(limit)) }
        let notes = (ranked.map(\.0) + parts.indices.filter { i in !ranked.contains { $0.0 == i } })
            .compactMap { i in parts[i].note.flatMap { $0.isEmpty ? nil : (i, $0) } }
        var kept: [(Int, String)] = []
        var room = limit - out.count - 20
        for n in notes where n.1.count + 30 <= room { kept.append(n); room -= n.1.count + 30 }
        if !kept.isEmpty { out += "\n\nNotes:" + kept.sorted { $0.0 < $1.0 }.map { "\n[\(pagesLabel(parts[$0.0]))] \($0.1)" }.joined() }
        return String(out.prefix(limit))
    }

    private static let common: Set<String> = ["the", "and", "for", "what", "how", "does", "did", "was", "were", "are", "this", "that", "with", "from", "into", "about", "who", "why", "when", "where", "which", "can", "should", "you", "your", "have", "has", "there", "they", "them", "book", "document", "page", "say", "says", "tell"]

    static func terms(_ t: String) -> [String] {
        t.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 1 && !common.contains($0) }.map(stem)
    }
    static func counts(_ t: String) -> [String: Int] { terms(t).reduce(into: [:]) { $0[$1, default: 0] += 1 } }

    /// "tyres" and "tyre", "changing" and "change" should meet.
    static func stem(_ w: String) -> String {
        for e in ["ing", "ed", "es", "s", "e"] where w.count - e.count >= 3 && w.hasSuffix(e) { return String(w.dropLast(e.count)) }
        return w
    }
}
