// BookShelf — long documents in chats. A model on the phone holds a few pages at a time, so
// it gets the passages that match the question, and the notes from reading it overnight once
// there are some (HubKit's BookNotes). Kept next to the attachment, on this phone.

import Foundation
import PDFKit
import HubKit

enum BookShelf {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var open: [String: BookNotes] = [:]
    /// Lookups already done. Every turn asks for the whole chat's again, and they have to
    /// come out the same, or the model reads the chat from the start.
    nonisolated(unsafe) private static var found: [String: String] = [:]

    private static func context(_ b: BookNotes, _ a: Attachment, _ question: String, _ limit: Int, brief: Bool) -> String {
        let key = "\(a.fileName)|\(limit)|\(brief)|\(question)"
        lock.lock(); let have = found[key]; lock.unlock()
        if let have { return have }
        let s = b.context(for: question, limit: limit, brief: brief)
        lock.lock(); if found.count > 400 { found.removeAll() }; found[key] = s; lock.unlock()
        return s
    }

    private static func file(_ a: Attachment) -> URL { HubPaths.dir("books").appendingPathComponent(a.fileName + ".json") }

    /// The document ready to search, or nil when it has no text (a scan, a photo).
    static func book(_ a: Attachment) -> BookNotes? {
        lock.lock(); defer { lock.unlock() }
        if let b = open[a.fileName] { return b }
        let b: BookNotes
        if let d = try? Data(contentsOf: file(a)), let saved = try? JSONDecoder().decode(BookNotes.self, from: d) {
            b = saved
        } else if a.kind == .pdf, let pdf = PDFDocument(url: AttachmentStore.url(a)) {
            b = BookNotes(title: a.displayName, pages: (0..<pdf.pageCount).map { pdf.page(at: $0)?.string ?? "" })
        } else if a.kind == .text, let d = AttachmentStore.data(a) {
            b = BookNotes(title: a.displayName, pages: [String(decoding: d, as: UTF8.self)], hasPages: false)
        } else if AttachmentText.isMedia(a), let t = AttachmentText.cached(a) {
            b = BookNotes(title: a.displayName, pages: [t], hasPages: false)
        } else { return nil }
        guard !b.parts.isEmpty else { return nil }
        open[a.fileName] = b
        return b
    }

    static func save(_ b: BookNotes, for a: Attachment) {
        lock.lock(); open[a.fileName] = b; lock.unlock()
        do { try JSONEncoder().encode(b).write(to: file(a), options: .atomic) }
        catch { Task { @MainActor in DiagnosticsCenter.shared.recordError("Reading", "Couldn't save the notes: \(error.localizedDescription)") } }
    }

    static func delete(_ a: Attachment) {
        lock.lock(); open[a.fileName] = nil; lock.unlock()
        try? FileManager.default.removeItem(at: file(a))
    }

    /// The text a small-memory model gets for a message: its own words, its attachments
    /// (a long one as what matches the question), and for a later question the matching
    /// passages of the long ones attached before. `room`: characters for one document.
    static func text(_ m: Message, after earlier: ArraySlice<Message>, room: Int, skip: (Attachment) -> Bool = { _ in false }) -> String {
        var s = m.text
        func add(_ t: String) { if !t.isEmpty { s += (s.isEmpty ? "" : "\n\n") + t } }
        for a in m.attachments where !skip(a) {
            if let b = book(a), b.length > room { add(context(b, a, m.text, room, brief: false)) } else { add(AttachmentText.inline(a)) }
        }
        if m.attachments.isEmpty, !m.text.isEmpty {
            let before = earlier.filter { $0.role == .user }.flatMap(\.attachments)
            if let a = before.last(where: { a in !skip(a) && a.kind != .image && (book(a)?.length ?? 0) > room }), let b = book(a) {
                add(context(b, a, m.text, room / 3, brief: true))
            }
        }
        return s
    }
}
