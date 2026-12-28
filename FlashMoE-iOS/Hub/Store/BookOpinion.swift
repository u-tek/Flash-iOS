/*
 * BookOpinion.swift — a second opinion on a reply from the books on the phone: each of its
 * sentences with a figure, a date or a name in it is looked up in the offline library, and
 * the passage that's about the same is shown as the book has it. It's found or not found;
 * whether the two agree is for the reader to see. Works without a model and without internet.
 */

import SwiftUI
import Observation
import HubKit
import ZimKit

/// The reply it's about.
struct OpinionSpot: Identifiable, Hashable {
    let id: String
    let reply: String
    var question = ""
}

@MainActor
@Observable
final class BookOpinion {
    struct Found: Hashable, Sendable {
        let passage: BookPassage
        let title: String
        let book: String
        /// zim://<book>/<page>
        let url: String
    }
    enum Answer: Hashable, Sendable { case found(Found), missing }

    let spot: OpinionSpot
    private(set) var statements: [Statement] = []
    /// By statement; those that aren't here yet are still looked for.
    private(set) var answers: [Int: Answer] = [:]
    private(set) var isDone = false
    /// Where it looked.
    @ObservationIgnored private var books: [String] = []

    init(_ spot: OpinionSpot) { self.spot = spot }

    /// The last few are kept while the app is open.
    private static var all: [BookOpinion] = []
    static func on(_ spot: OpinionSpot) -> BookOpinion {
        if let o = all.first(where: { $0.spot == spot }) { return o }
        let o = BookOpinion(spot)
        all = Array(all.suffix(11)) + [o]
        return o
    }

    /// There's a book to look in, or the library is still being read.
    static var mayLook: Bool { OfflineLibrary.shared.scanning || !OfflineLibrary.shared.enabledBooks.isEmpty }

    /// How many were found.
    var count: Int { answers.values.filter { if case .found = $0 { return true }; return false }.count }

    /// Looks up what hasn't been yet. False when there's no book.
    func look() async -> Bool {
        while OfflineLibrary.shared.scanning {
            try? await Task.sleep(for: .milliseconds(150))
            if Task.isCancelled { return true }
        }
        let shelf = OfflineLibrary.shared.enabledBooks, names = shelf.map(\.id)
        guard !shelf.isEmpty else { return false }
        if books != names { books = names; answers = [:]; isDone = false }   // another book may have it
        guard !isDone else { return true }
        let said = spot.reply, asked = spot.question
        if statements.isEmpty { statements = await Task.detached(priority: .userInitiated) { SecondOpinion.statements(in: said, question: asked) }.value }
        let pages = BookPages()
        for s in statements where answers[s.id] == nil {
            let found = await Self.find(s, in: shelf, pages)
            if Task.isCancelled { return true }
            let answer: Answer = found.map { Answer.found($0) } ?? Answer.missing
            withAnimation(Theme.Motion.quick) { answers[s.id] = answer }
        }
        isDone = true
        return true
    }

    /// The best passage in the articles that may be about it.
    nonisolated private static func find(_ s: Statement, in books: [ZimBook], _ pages: BookPages) async -> Found? {
        let work = Task.detached(priority: .userInitiated) { () -> Found? in
            var hits = OfflineSearch.find("", extra: s.lookUp, books: books, limit: 6)
            for h in OfflineSearch.find(s.text, books: books, limit: 4) where !hits.contains(h) { hits.append(h) }
            var best: Found?
            for h in hits {
                if Task.isCancelled { return nil }
                guard let p = pages.page(h)?.passage(for: s) else { continue }
                if let b = best?.passage, b.hasAll == p.hasAll ? b.score >= p.score : b.hasAll { continue }
                best = Found(passage: p, title: h.title, book: h.book.title, url: h.url)
                if p.hasAll { break }
            }
            return best
        }
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }
}

/// Articles read for one reply: its sentences are mostly about the same few.
private final class BookPages: @unchecked Sendable {
    private let lock = NSLock()
    private var read: [String: BookPage] = [:]

    func page(_ h: OfflineHit) -> BookPage? {
        if let p = lock.withLock({ read[h.url] }) { return p }
        guard let z = ZimShelf.shared.archive(h.book.id), let data = try? z.content(h.entry) else { return nil }
        let p = BookPage(title: h.title, text: ZimText.plainText(html: String(decoding: data, as: UTF8.self), maxCharacters: 80_000))
        lock.withLock {
            if read.count > 11 { read = [:] }   // the memory of a phone
            read[h.url] = p
        }
        return p
    }
}
