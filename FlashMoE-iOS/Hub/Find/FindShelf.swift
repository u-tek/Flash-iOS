/*
 * FindShelf.swift — the two files with what's kept about everything that can be found (HubKit's
 * FindIndex): one for chats, files, recordings and pictures, and one for the journal, in the
 * journal's own folder and as hard to get at as its entries. Both are left out of backups with
 * the rest of the app's folder. Their contents go nowhere: not to a model, Spotlight or the log.
 */

import Foundation
import HubKit

actor FindShelf {
    static let main = FindShelf(HubPaths.dir("find").appendingPathComponent("passages"), isJournal: false)
    static let journal = FindShelf(HubPaths.dir("journal").appendingPathComponent("passages"), isJournal: true)

    struct Known: Sendable { var stamp: UInt64; var date: Date; var passages: Int; var open: Int }

    private let file: URL
    private let isJournal: Bool
    private var index: FindIndex?
    /// the next change writes the whole file
    private var isBroken = false
    private var used = Date()

    /// Things that were being read when it had to stop.
    private(set) var late = Set<String>()
    func wasLate(_ id: String) { late.insert(id) }

    private init(_ file: URL, isJournal: Bool) { self.file = file; self.isJournal = isJournal }

    /// Reads the file. false: it can't be read now (the phone is locked), so it's left alone.
    private func isOpen() -> Bool {
        used = Date()
        if index != nil { return true }
        if FileManager.default.fileExists(atPath: file.path) {
            guard let d = try? Data(contentsOf: file) else { return false }
            index = FindIndex(d)
            isBroken = index?.isCut ?? true
        } else { isBroken = true }
        if index == nil { index = FindIndex(maker: "", dimension: 0) }
        return true
    }

    // MARK: what's in it

    func known() -> [String: Known]? {
        guard isOpen(), let index else { return nil }
        return index.sources.mapValues { Known(stamp: $0.stamp, date: $0.date, passages: $0.rows.count, open: $0.open.count) }
    }
    func source(_ id: String) -> FindIndex.Source? { isOpen() ? index?[id] : nil }
    var needsOrdinary: Bool { index?.needsOrdinary ?? false }

    func search(_ q: String, _ sense: (kind: MeaningModel.Kind, vector: [Float])?, limit: Int, among ids: Set<String>) -> [FindIndex.Hit] {
        guard isOpen(), let index else { return [] }
        let vector = sense.flatMap { $0.kind.id == index.maker ? $0.vector : nil }
        return index.search(q, vector: vector, limit: limit) { ids.contains($0) }
    }

    // MARK: changing it

    /// The model whose vectors go in from here on. Another one than before: they're all worked
    /// out again. false: what's there came from a better one, and stays.
    func use(_ k: MeaningModel.Kind) -> Bool {
        guard isOpen(), let old = index?.maker else { return false }
        if old == k.id, index?.dimension == k.dimension { return true }
        if k.isOlder, !old.isEmpty, !old.hasPrefix("sentences ") { return false }
        index?.change(maker: k.id, dimension: k.dimension)
        saveAll()
        return true
    }

    func put(_ s: FindIndex.Source) {
        guard isOpen(), let d = index?.put(s) else { return }
        save(d)
    }
    func putOrdinary(_ v: [[Float]?]) {
        guard isOpen(), let d = index?.putOrdinary(v) else { return }
        save(d)
    }

    /// An entry was deleted: nothing of it stays in the file.
    func drop(_ id: String) {
        guard isOpen(), index?[id] != nil else { return }
        _ = index?.remove([id])
        saveAll()
    }

    /// Only these are still there. Of what's gone nothing stays in the file either.
    func keep(_ ids: Set<String>) {
        guard isOpen(), let gone = index?.ids.subtracting(ids), !gone.isEmpty else { return }
        _ = index?.remove(gone)
        saveAll()
    }

    private func save(_ added: Data) {
        guard !added.isEmpty else { return }
        if isBroken || index?.isWasteful == true { saveAll(); return }
        do {
            let h = try FileHandle(forWritingTo: file)
            defer { try? h.close() }
            _ = try h.seekToEnd()
            try h.write(contentsOf: added)
        } catch { isBroken = true }
    }

    private func saveAll() {
        guard let d = index?.whole() else { return }
        do {
            try d.write(to: file, options: isJournal ? [.atomic, .completeFileProtection] : [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            isBroken = false
        } catch { isBroken = true }
    }

    /// Out of memory again, once nobody has used it for a while.
    func rest(after seconds: Double = 120) {
        if -used.timeIntervalSinceNow >= seconds { index = nil }
    }

    /// There's no journal any more.
    func empty() {
        index = nil
        try? FileManager.default.removeItem(at: file)
    }
}
