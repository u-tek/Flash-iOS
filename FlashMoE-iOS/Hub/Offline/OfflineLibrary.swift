/*
 * OfflineLibrary.swift — offline knowledge on the phone: Wikipedia and other Kiwix
 * libraries (.zim files) that Answers, the chat agent and the reader use with no
 * internet.
 *
 * Files live in Documents/Offline Library, so they also show up in the Files app and
 * in File Sharing on a PC (Apple Devices / iTunes): big downloads can be copied over
 * a cable instead of Wi-Fi. They are excluded from iCloud backup.
 */

import Foundation
import HubKit
import NaturalLanguage
import Observation
import ZimKit

struct ZimBook: Identifiable, Hashable, Sendable {
    let id: String              // file name without ".zim"
    let url: URL
    var title: String
    var language: String
    var summary: String
    var date: String
    var articleCount: Int
    var size: UInt64
    var oldScheme: Bool
}

/// Opened archives, safe to use from any thread.
final class ZimShelf: @unchecked Sendable {
    static let shared = ZimShelf()
    private let lock = NSLock()
    private var open: [String: ZimArchive] = [:]
    private var used: [ZimBook] = []

    static var folder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let f = docs.appendingPathComponent("Offline Library", isDirectory: true)
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }

    /// Books Answers and the agent search (enabled ones).
    var books: [ZimBook] { lock.withLock { used } }
    var hasBooks: Bool { lock.withLock { !used.isEmpty } }

    func setBooks(_ b: [ZimBook]) {
        lock.withLock {
            used = b
            let keep = Set(b.map(\.id))
            open = open.filter { keep.contains($0.key) }
        }
    }

    func archive(_ id: String) -> ZimArchive? {
        if let a = lock.withLock({ open[id] }) { return a }
        var url = Self.folder.appendingPathComponent(id + ".zim")
        if !FileManager.default.fileExists(atPath: url.path) {
            // links can come back lower-cased
            let files = (try? FileManager.default.contentsOfDirectory(atPath: Self.folder.path)) ?? []
            guard let f = files.first(where: { $0.lowercased() == (id + ".zim").lowercased() }) else { return nil }
            url = Self.folder.appendingPathComponent(f)
        }
        guard let a = try? ZimArchive(url: url) else { return nil }
        lock.withLock { open[id] = a }
        return a
    }

    func forget(_ id: String) { lock.withLock { open[id] = nil } }
}

@MainActor
@Observable
final class OfflineLibrary {
    static let shared = OfflineLibrary()

    private(set) var books: [ZimBook] = []
    private(set) var scanning = false
    /// Books switched off for answers (stored by id).
    private(set) var disabled: Set<String>

    private static let disabledKey = "hub.offline.disabled"

    init() {
        disabled = Set(UserDefaults.standard.stringArray(forKey: Self.disabledKey) ?? [])
        refresh()
    }

    var enabledBooks: [ZimBook] { books.filter { !disabled.contains($0.id) } }

    func isEnabled(_ b: ZimBook) -> Bool { !disabled.contains(b.id) }

    func setEnabled(_ b: ZimBook, _ on: Bool) {
        if on { disabled.remove(b.id) } else { disabled.insert(b.id) }
        UserDefaults.standard.set(Array(disabled), forKey: Self.disabledKey)
        ZimShelf.shared.setBooks(enabledBooks)
    }

    /// Re-reads the folder (new downloads, files copied in through the Files app).
    func refresh() {
        scanning = true
        Task.detached(priority: .utility) {
            let found = Self.scan()
            await MainActor.run {
                self.books = found
                self.scanning = false
                ZimShelf.shared.setBooks(self.enabledBooks)
            }
        }
    }

    nonisolated private static func scan() -> [ZimBook] {
        let fm = FileManager.default
        let folder = ZimShelf.folder
        // files dropped into the app's top folder (PC File Sharing) move into the library
        let docs = folder.deletingLastPathComponent()
        for f in (try? fm.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension.lowercased() == "zim" {
            let dest = folder.appendingPathComponent(f.lastPathComponent)
            if !fm.fileExists(atPath: dest.path) { try? fm.moveItem(at: f, to: dest) }
        }
        let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        var out: [ZimBook] = []
        for f in files where f.pathExtension.lowercased() == "zim" {
            var url = f
            var rv = URLResourceValues()
            rv.isExcludedFromBackup = true
            try? url.setResourceValues(rv)
            let id = f.deletingPathExtension().lastPathComponent
            guard let z = ZimShelf.shared.archive(id) else { continue }
            let size = (try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { UInt64($0) } ?? z.fileSize
            out.append(ZimBook(id: id, url: f,
                               title: z.metadata("Title") ?? id,
                               language: z.metadata("Language") ?? "",
                               summary: z.metadata("Description") ?? "",
                               date: z.metadata("Date") ?? "",
                               articleCount: (try? z.titleCount()) ?? 0,
                               size: size,
                               oldScheme: z.contentNamespace == "A"))
        }
        return out.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    func delete(_ b: ZimBook) {
        ZimShelf.shared.forget(b.id)
        try? FileManager.default.removeItem(at: b.url)
        refresh()
    }

    /// Copies .zim files picked in the Files app into the library.
    func importFiles(_ urls: [URL]) async throws {
        for u in urls {
            let scoped = u.startAccessingSecurityScopedResource()
            defer { if scoped { u.stopAccessingSecurityScopedResource() } }
            guard u.pathExtension.lowercased() == "zim" else { continue }
            let dest = ZimShelf.folder.appendingPathComponent(u.lastPathComponent)
            if FileManager.default.fileExists(atPath: dest.path) { continue }
            try await Task.detached(priority: .utility) { try FileManager.default.copyItem(at: u, to: dest) }.value
        }
        refresh()
    }
}

// MARK: - Search

struct OfflineHit: Sendable, Hashable {
    let book: ZimBook
    let entry: ZimEntry
    var title: String { entry.title }
    /// zim://<book>/<path> — opens in the offline reader.
    var url: String { OfflineLinks.url(book: book, entry: entry) }
}

enum OfflineLinks {
    static func url(book: ZimBook, entry: ZimEntry) -> String {
        let path = book.oldScheme ? "\(entry.namespace)/\(entry.path)" : entry.path
        let enc = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "?#"))) ?? path
        return "zim://\(book.id)/\(enc)"
    }
}

enum OfflineSearch {
    /// Articles about the question's topics: phrases of the question are looked up as
    /// titles, longest first (so "black hole" wins over "black" and "hole"). `extra`
    /// holds titles a model suggested.
    static func find(_ question: String, extra: [String] = [], books: [ZimBook], limit: Int) -> [OfflineHit] {
        var hits: [OfflineHit] = []
        var seen = Set<String>()
        func add(_ book: ZimBook, _ e: ZimEntry) -> Bool {
            let key = book.id + "/" + e.path
            guard seen.insert(key).inserted else { return false }
            hits.append(OfflineHit(book: book, entry: e))
            return true
        }
        for t in extra {
            for b in books {
                guard hits.count < limit, let z = ZimShelf.shared.archive(b.id) else { continue }
                if let e = (try? z.article(titled: t)) ?? nil { _ = add(b, e) }
            }
        }
        let words = tokens(question)
        var covered = [Bool](repeating: false, count: words.count)
        for n in stride(from: min(5, words.count), through: 1, by: -1) where hits.count < limit {
            for start in 0...(words.count - n) where hits.count < limit {
                let span = start..<(start + n)
                if span.allSatisfy({ covered[$0] }) { continue }
                let first = words[span.lowerBound].lowercased(), last = words[span.upperBound - 1].lowercased()
                if ZimText.stopWords.contains(first) || ZimText.stopWords.contains(last) || questionWords.contains(first) { continue }
                let phrase = words[span].joined(separator: " ")
                if n == 1 && (phrase.count < 4 || commonWords.contains(phrase.lowercased())) { continue }
                for b in books {
                    guard let z = ZimShelf.shared.archive(b.id),
                          let e = (try? z.article(titled: phrase)) ?? nil else { continue }
                    if add(b, e) { for k in span { covered[k] = true } }
                    break
                }
            }
        }
        return hits
    }

    /// The paragraphs of an article that best answer the question.
    static func passages(_ hit: OfflineHit, question: String, count: Int, maxCharacters: Int) -> String {
        guard let z = ZimShelf.shared.archive(hit.book.id), let data = try? z.content(hit.entry) else { return "" }
        let text = ZimText.plainText(html: String(decoding: data, as: UTF8.self), maxCharacters: 80_000)
        let parts = ZimText.passages(text, size: 700)
        var out = ZimText.best(parts, for: question, limit: count).joined(separator: "\n\n")
        if out.count > maxCharacters { out = String(out.prefix(maxCharacters)) + "…" }
        return out
    }

    /// Words of the question with their spelling kept (titles are case-sensitive).
    static func tokens(_ s: String) -> [String] {
        var out: [String] = []
        let tagger = NLTokenizer(unit: .word)
        tagger.string = s
        tagger.enumerateTokens(in: s.startIndex..<s.endIndex) { r, _ in
            out.append(String(s[r]))
            return out.count < 40
        }
        return out
    }

    static let questionWords: Set<String> = ["who", "what", "when", "where", "why", "how", "which", "whose", "explain",
                                             "describe", "tell", "define", "compare", "list", "give", "show", "summarize"]
    static let commonWords: Set<String> = ["work", "works", "made", "make", "used", "use", "uses", "mean", "means", "happen",
                                           "happened", "difference", "between", "first", "best", "long", "big", "good",
                                           "people", "thing", "things", "year", "years", "today", "really", "kind", "type"]
}

// MARK: - Chat tool

/// Lets the chat (cloud or on-device model) look things up in the offline libraries.
struct OfflineLookupTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "offline_lookup",
                 description: "Look up a topic in the offline libraries stored on this phone (Wikipedia and others). Works with no internet. Returns the most relevant paragraphs of the best-matching articles.",
                 parameters: ["type": "object",
                              "properties": ["query": ["type": "string", "description": "A topic (\"black hole\") or a question"],
                                             "titles": ["type": "array", "items": ["type": "string"],
                                                        "description": "Exact article titles to open, if you know them"]],
                              "required": ["query"]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let q = arguments["query"]?.stringValue, !q.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .error("Missing query")
        }
        let titles = arguments["titles"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let books = ZimShelf.shared.books
        guard !books.isEmpty else { return .error("No offline library on this phone yet (Settings → Offline library).") }
        let hits = await Task.detached(priority: .userInitiated) { OfflineSearch.find(q, extra: titles, books: books, limit: 3) }.value
        if hits.isEmpty {
            return ToolOutput("No article matched “\(q)”. Try a shorter topic name, or pass exact titles.")
        }
        let out = await Task.detached(priority: .userInitiated) { () -> String in
            hits.map { h in
                "## \(h.title) (\(h.book.title))\n\(OfflineSearch.passages(h, question: q, count: 3, maxCharacters: 3_000))"
            }.joined(separator: "\n\n")
        }.value
        return ToolOutput(out)
    }
}
