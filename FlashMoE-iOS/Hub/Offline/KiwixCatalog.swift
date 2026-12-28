/*
 * KiwixCatalog.swift — browse and download offline libraries from Kiwix
 * (library.kiwix.org): Wikipedia in every language and size, Wiktionary, Wikivoyage,
 * Stack Exchange sites, Project Gutenberg, iFixit and more, all free.
 *
 * The catalog is an OPDS (Atom) feed queried live, a page at a time; nothing is
 * stored. Downloads go through a background URLSession, so they continue while the
 * app is closed and resume after a dropped connection.
 */

import Foundation
import HubKit
import Observation

struct KiwixBook: Identifiable, Hashable, Sendable {
    var id: String
    var title = ""
    var summary = ""
    var language = ""
    var name = ""
    var flavour = ""
    var category = ""
    var articleCount = 0
    var size: UInt64 = 0
    var date = ""
    var link = ""

    /// The .zim file itself (the catalog links a .meta4 mirror list next to it).
    var fileURL: URL? {
        let s = link.hasSuffix(".meta4") ? String(link.dropLast(6)) : link
        return URL(string: s)
    }
    var fileName: String { fileURL?.lastPathComponent ?? (name + ".zim") }

    /// What the flavour means, in plain words.
    var flavourLabel: String {
        switch flavour {
        case "maxi": return "Full, with pictures"
        case "nopic": return "Full text, no pictures"
        case "mini": return "Introductions only"
        case "": return ""
        default: return flavour.capitalized
        }
    }
}

enum KiwixCatalog {
    static let endpoint = "https://library.kiwix.org/catalog/v2/entries"

    enum Category: String, CaseIterable, Identifiable {
        case wikipedia, wiktionary, wikivoyage, wikibooks, stackExchange = "stack_exchange", gutenberg, other = ""
        var id: String { rawValue }
        var title: String {
            switch self {
            case .wikipedia: return "Wikipedia"
            case .wiktionary: return "Wiktionary"
            case .wikivoyage: return "Wikivoyage"
            case .wikibooks: return "Wikibooks"
            case .stackExchange: return "Stack Exchange"
            case .gutenberg: return "Books"
            case .other: return "Everything"
            }
        }
    }

    /// One page of the catalog. `language` is ISO 639-3 ("eng"), nil for all.
    static func fetch(query: String, category: Category, language: String?, start: Int = 0, count: Int = 40) async throws -> [KiwixBook] {
        var c = URLComponents(string: endpoint)!
        var items = [URLQueryItem(name: "count", value: String(count)), URLQueryItem(name: "start", value: String(start))]
        if let language, !language.isEmpty { items.append(URLQueryItem(name: "lang", value: language)) }
        if category != .other { items.append(URLQueryItem(name: "category", value: category.rawValue)) }
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { items.append(URLQueryItem(name: "q", value: q)) }
        c.queryItems = items
        var r = URLRequest(url: c.url!)
        r.timeoutInterval = 20
        let (data, resp) = try await URLSession.shared.data(for: r.leaving(.search))
        if let h = resp as? HTTPURLResponse, h.statusCode != 200 {
            throw ProviderError("The Kiwix library answered HTTP \(h.statusCode). Try again in a moment.")
        }
        return parse(data)
    }

    /// Every entry with this exact book name (all flavours and dates).
    static func fetch(name: String) async throws -> [KiwixBook] {
        var c = URLComponents(string: endpoint)!
        c.queryItems = [URLQueryItem(name: "name", value: name), URLQueryItem(name: "count", value: "20")]
        var r = URLRequest(url: c.url!)
        r.timeoutInterval = 20
        let (data, resp) = try await URLSession.shared.data(for: r.leaving(.search))
        if let h = resp as? HTTPURLResponse, h.statusCode != 200 {
            throw ProviderError("The Kiwix library answered HTTP \(h.statusCode).")
        }
        return parse(data).filter { $0.name == name || $0.name.hasPrefix(name + "_") }
    }

    static func parse(_ data: Data) -> [KiwixBook] {
        let p = OPDSParser()
        let x = XMLParser(data: data)
        x.delegate = p
        x.parse()
        return p.books
    }

    /// The phone's language as Kiwix writes it ("eng", "fra"...).
    static var deviceLanguage: String {
        Locale.current.language.languageCode?.identifier(.alpha3) ?? "eng"
    }
}

private final class OPDSParser: NSObject, XMLParserDelegate {
    var books: [KiwixBook] = []
    private var cur: KiwixBook?
    private var text = ""
    private var depth = 0          // inside <author>/<publisher>, whose <name> isn't the book's

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        text = ""
        switch name {
        case "entry": cur = KiwixBook(id: "")
        case "author", "publisher": depth += 1
        case "link":
            if attributes["rel"] == "http://opds-spec.org/acquisition/open-access", let href = attributes["href"] {
                cur?.link = href
                if let l = attributes["length"], let n = UInt64(l) { cur?.size = n }
            }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { text = "" }
        switch name {
        case "entry":
            if let b = cur, !b.link.isEmpty { books.append(b) }
            cur = nil
        case "author", "publisher": depth = max(0, depth - 1)
        case "id": cur?.id = t.replacingOccurrences(of: "urn:uuid:", with: "")
        case "title": cur?.title = t
        case "summary": cur?.summary = t
        case "language": cur?.language = t
        case "name": if depth == 0 { cur?.name = t }
        case "flavour": cur?.flavour = t
        case "category": cur?.category = t
        case "articleCount": cur?.articleCount = Int(t) ?? 0
        case "dc:issued", "issued": cur?.date = String(t.prefix(10))
        default: break
        }
    }
}

// MARK: - Download

@MainActor
@Observable
final class KiwixDownloader {
    static let shared = KiwixDownloader()

    enum Status: Equatable { case idle, downloading, paused, failed(String) }

    private(set) var book: KiwixBook?
    private(set) var status: Status = .idle
    private(set) var received: Int64 = 0
    private(set) var expected: Int64 = 0
    private(set) var bytesPerSecond: Double = 0
    /// Waiting their turn (one file downloads at a time).
    var queue: [KiwixBook] = []

    @ObservationIgnored private let worker = Worker()
    @ObservationIgnored private var lastSample: (Date, Int64)?

    nonisolated static let sessionIdentifier = "com.flashmoe.offline-download"
    private static let bookKey = "hub.offline.download"

    init() {
        if let d = UserDefaults.standard.data(forKey: Self.bookKey), let b = try? JSONDecoder().decode(StoredBook.self, from: d) {
            book = b.book
            status = .paused
        }
        worker.owner = self
        worker.start()
    }

    var progress: Double { expected > 0 ? Double(received) / Double(expected) : 0 }

    func start(_ b: KiwixBook) {
        guard let url = b.fileURL else { status = .failed("This entry has no download link."); return }
        let busy: Bool = { if case .downloading = status { return true }; if case .paused = status { return true }; return false }()
        if busy, book?.id != b.id {
            // runs when the current one finishes
            if !queue.contains(where: { $0.id == b.id }) { queue.append(b) }
            return
        }
        let free = (try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage) ?? 0
        if b.size > 0, Int64(b.size) + 500_000_000 > free {
            status = .failed("Not enough free space: needs \(Self.bytes(Int64(b.size))), \(Self.bytes(free)) free.")
            return
        }
        book = b
        received = 0
        expected = Int64(b.size)
        status = .downloading
        save()
        worker.begin(url, name: b.fileName)
    }

    func pause() {
        guard status == .downloading else { return }
        status = .paused
        worker.pause()
    }

    func resume() {
        guard let b = book, let url = b.fileURL else { return }
        status = .downloading
        worker.resume(url, name: b.fileName)
    }

    func cancel() {
        worker.cancel()
        book = nil
        status = .idle
        received = 0
        expected = 0
        UserDefaults.standard.removeObject(forKey: Self.bookKey)
        if !queue.isEmpty { start(queue.removeFirst()) }
    }

    var backgroundCompletionHandler: (() -> Void)? {
        get { worker.completion }
        set { worker.completion = newValue }
    }

    // called by the worker on the main actor
    fileprivate func progressed(_ got: Int64, _ total: Int64) {
        if status != .downloading, book != nil { status = .downloading }
        received = got
        if total > 0 { expected = total }
        let now = Date()
        if let last = lastSample {
            let dt = now.timeIntervalSince(last.0)
            if dt >= 1 {
                bytesPerSecond = max(0, Double(got - last.1) / dt)
                lastSample = (now, got)
            }
        } else {
            lastSample = (now, got)
        }
    }

    fileprivate func finished(_ error: String?) {
        lastSample = nil
        if let error {
            status = .failed(error)
            return
        }
        if let b = book { RoutineWatch.shared.ready(.download, id: b.id, "“\(b.title)” is downloaded to the offline library.") }
        book = nil
        status = .idle
        UserDefaults.standard.removeObject(forKey: Self.bookKey)
        OfflineLibrary.shared.refresh()
        if !queue.isEmpty { start(queue.removeFirst()) }
    }

    private struct StoredBook: Codable {
        var id, title, link, name: String
        var size: UInt64
        var book: KiwixBook { KiwixBook(id: id, title: title, name: name, size: size, link: link) }
    }

    private func save() {
        guard let b = book else { return }
        let s = StoredBook(id: b.id, title: b.title, link: b.link, name: b.name, size: b.size)
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: Self.bookKey) }
    }

    nonisolated static func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

    /// The URLSession side: runs on the session's queue and reports to the main actor.
    final class Worker: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        weak var owner: KiwixDownloader?
        var completion: (() -> Void)?
        private var session: URLSession!
        private var task: URLSessionDownloadTask?
        private var name = ""
        private var resumeData: Data?

        private var resumeURL: URL {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            return base.appendingPathComponent("offline-resume.data")
        }

        func start() {
            let c = URLSessionConfiguration.background(withIdentifier: KiwixDownloader.sessionIdentifier)
            c.isDiscretionary = false
            c.sessionSendsLaunchEvents = true
            c.allowsCellularAccess = false
            c.timeoutIntervalForResource = 7 * 24 * 3600
            session = URLSession(configuration: c, delegate: self, delegateQueue: nil)
            resumeData = try? Data(contentsOf: resumeURL)
            name = UserDefaults.standard.string(forKey: "hub.offline.downloadName") ?? ""
            session.getTasksWithCompletionHandler { [weak self] _, _, tasks in
                if let t = tasks.first { self?.task = t }
            }
        }

        func begin(_ url: URL, name: String) {
            task?.cancel()
            setResume(nil)
            setName(name)
            let t = session.downloadTask(with: url)
            task = t
            t.resume()
        }

        func resume(_ url: URL, name: String) {
            setName(name)
            if let task, task.state == .running || task.state == .suspended { task.resume(); return }
            let t = resumeData.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: url)
            setResume(nil)
            task = t
            t.resume()
        }

        func pause() {
            task?.cancel(byProducingResumeData: { [weak self] d in self?.setResume(d) })
            task = nil
        }

        func cancel() {
            task?.cancel()
            task = nil
            setResume(nil)
        }

        private func setResume(_ d: Data?) {
            resumeData = d
            if let d { try? d.write(to: resumeURL, options: .atomic) } else { try? FileManager.default.removeItem(at: resumeURL) }
        }

        private func setName(_ n: String) {
            name = n
            UserDefaults.standard.set(n, forKey: "hub.offline.downloadName")
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            Task { @MainActor [weak self] in self?.owner?.progressed(totalBytesWritten, totalBytesExpectedToWrite) }
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
            // must move the file before returning
            var err: String?
            if let h = downloadTask.response as? HTTPURLResponse, !(200...299).contains(h.statusCode) {
                err = "The download server answered HTTP \(h.statusCode)."
            } else {
                let safe = (name.isEmpty ? (downloadTask.originalRequest?.url?.lastPathComponent ?? "library.zim") : name)
                    .replacingOccurrences(of: "/", with: "_")
                var dest = ZimShelf.folder.appendingPathComponent(safe.hasSuffix(".zim") ? safe : safe + ".zim")
                try? FileManager.default.removeItem(at: dest)
                do {
                    try FileManager.default.moveItem(at: location, to: dest)
                    var rv = URLResourceValues()
                    rv.isExcludedFromBackup = true
                    try? dest.setResourceValues(rv)
                } catch {
                    err = "Couldn't save the file: \(error.localizedDescription)"
                }
            }
            task = nil
            setResume(nil)
            let e = err
            Task { @MainActor [weak self] in self?.owner?.finished(e) }
        }

        func urlSession(_ session: URLSession, task t: URLSessionTask, didCompleteWithError error: (any Error)?) {
            guard let error else { return }
            let ns = error as NSError
            if let d = ns.userInfo[NSURLSessionDownloadTaskResumeData] as? Data { setResume(d) }
            if ns.code == NSURLErrorCancelled { return }      // pause or cancel
            task = nil
            let msg = ns.code == NSURLErrorNotConnectedToInternet || ns.code == NSURLErrorNetworkConnectionLost
                ? "The connection dropped. Tap Resume to continue where it stopped."
                : error.localizedDescription
            Task { @MainActor [weak self] in self?.owner?.finished(msg) }
        }

        func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
            DispatchQueue.main.async { [weak self] in
                self?.completion?()
                self?.completion = nil
            }
        }
    }
}
