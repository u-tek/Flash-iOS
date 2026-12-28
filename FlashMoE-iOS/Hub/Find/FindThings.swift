/*
 * FindThings.swift — everything that can be found: chats, the files in the workspace and those
 * sent in chats, recordings, pictures with the words that made them, and the journal's entries.
 * What each one says, and in which of its parts: a message, a page, a second.
 */

import Foundation
import HubKit
import PDFKit
import UniformTypeIdentifiers

enum FindGroup: Int, CaseIterable, Sendable {
    case chats, files, recordings, pictures, journal

    var name: String {
        switch self {
        case .chats: "Chats"
        case .files: "Files"
        case .recordings: "Recordings"
        case .pictures: "Pictures"
        case .journal: "Journal"
        }
    }
}

struct FindThing: Sendable {
    enum What: Sendable {
        case chat(Conversation)
        case file(URL, Workspace.Stamp)
        /// sent in a chat
        case document(Attachment, chat: UUID)
        case recording(Recording)
        case picture(Attachment, words: String, chat: UUID)
        case entry(JournalEntry)
    }

    let id: String
    let what: What
    let name: String
    let date: Date

    var group: FindGroup {
        switch what {
        case .chat: .chats
        case .file, .document: .files
        case .recording: .recordings
        case .picture: .pictures
        case .entry: .journal
        }
    }

    // MARK: what there is

    /// The app's own lists, as they are now. Companions' chats aren't among them.
    struct Now: Sendable {
        var chats: [Conversation]
        var recordings: [Recording]

        @MainActor init() {
            chats = HubServices.shared.store.conversations.filter { !$0.isBlank }
            recordings = RecordingStore.shared.items
        }
    }

    /// Newest first. Looks through every chat and the workspace: not on the main thread.
    static func all(_ now: Now) -> [FindThing] {
        var out: [FindThing] = [], had = Set<UUID>()
        for c in now.chats {
            if Task.isCancelled { return [] }
            if !c.isPictureStudio { out.append(FindThing(id: "c:\(c.id.uuidString)", what: .chat(c), name: c.title, date: c.updatedAt)) }
            var asked = "", prompts: [String: String] = [:]
            for m in c.messages {
                switch m.role {
                case .user: asked = m.text.components(separatedBy: "\nLeave out: ").first ?? ""
                case .assistant: for k in m.toolCalls where k.name == "generate_image" { prompts[k.id] = k.arguments["prompt"]?.stringValue }
                default: break
                }
                // a picture that came with a tool's result stands right behind it
                var words: String? = m.role == .assistant ? asked : nil
                for p in m.parts {
                    switch p {
                    case .toolResult(let r): words = prompts[r.callId]
                    case .generatedImage(let a):
                        if let words, !words.isEmpty, had.insert(a.id).inserted { out.append(picture(a, words, c.id, m.createdAt)) }
                    case .attachment(let a) where !had.contains(a.id):
                        if FileRef.reads(a) {
                            had.insert(a.id)
                            out.append(FindThing(id: "a:\(a.id.uuidString)", what: .document(a, chat: c.id), name: a.displayName, date: m.createdAt))
                        } else if a.kind == .image, FileManager.default.fileExists(atPath: AttachmentText.sidecar(a).path) {
                            had.insert(a.id)
                            out.append(picture(a, "", c.id, m.createdAt))
                        }
                    default: break
                    }
                }
            }
        }
        for r in now.recordings { out.append(FindThing(id: "r:\(r.id.uuidString)", what: .recording(r), name: r.title, date: r.date)) }
        // the code of sites that were made isn't something to look for
        let files = Workspace.manifest(maxSize: 200_000_000).filter { !$0.key.hasPrefix("Sites/") }.sorted { $0.value.modified > $1.value.modified }
        for (path, stamp) in files.prefix(5000) {
            let url = Workspace.root.appendingPathComponent(path)
            out.append(FindThing(id: "f:\(path)", what: .file(url, stamp), name: url.lastPathComponent, date: Date(timeIntervalSince1970: stamp.modified)))
        }
        return out.sorted { $0.date > $1.date }
    }

    private static func picture(_ a: Attachment, _ words: String, _ chat: UUID, _ date: Date) -> FindThing {
        FindThing(id: "p:\(a.id.uuidString)", what: .picture(a, words: words, chat: chat), name: "", date: date)
    }

    static func entries(_ all: [JournalEntry]) -> [FindThing] {
        all.map { FindThing(id: id(entry: $0.id), what: .entry($0), name: $0.topics.joined(separator: " "), date: $0.at) }
    }
    static func id(entry: UUID) -> String { "j:\(entry.uuidString)" }

    // MARK: what it says

    /// Another number once there's something else in it.
    var stamp: UInt64 {
        switch what {
        case .chat(let c): Finding.mark(Self.outline(c))
        case .file(_, let s): Finding.mark("\(s.size) \(s.modified)")
        case .document(let a, _): Finding.mark("\(a.displayName) \(a.byteCount)")
        case .recording(let r): Finding.mark("\(r.title)\n\(r.segments?.count ?? 0) \(r.segments?.last?.text ?? "")\n\(r.notes ?? "")")
        case .picture(let a, let words, _): Finding.mark("\(words)\n\(FileManager.default.fileExists(atPath: AttachmentText.sidecar(a).path))")
        case .entry: Finding.mark(name + "\n" + parts().map(\.text).joined(separator: "\n"))
        }
    }

    private static func outline(_ c: Conversation) -> String {
        var s = c.title
        for m in c.messages { s += "\n\(m.id.uuidString) \(words(m).utf8.count)" }
        return s
    }

    /// Everything it says, by where. Cut short when the task it's in is cancelled.
    func parts() -> [FindIndex.Part] {
        var out: [FindIndex.Part] = []
        switch what {
        case .chat(let c):   // the newest first: of an endless chat only so much is kept
            for m in c.messages.reversed() where Self.isSaid(m) { out.append(FindIndex.Part(m.id.uuidString, Self.words(m))) }
        case .file(let u, _):
            if Self.reads(u) { out = Self.pages(u, isPDF: Self.isPDF(u)) }
        case .document(let a, _):
            out = Self.pages(AttachmentStore.url(a), isPDF: a.kind == .pdf)
        case .recording(let r):
            out = FindIndex.parts(of: r.lines)
            if let n = r.notes { out.append(FindIndex.Part("notes", n)) }
        case .picture(let a, let words, _):
            if !words.isEmpty { out.append(FindIndex.Part("words", words)) }
            if let seen = AttachmentText.cached(a), !seen.hasPrefix("(no ") {
                out.append(FindIndex.Part("seen", seen.replacingOccurrences(of: "Text found in the image:\n", with: "")))
            }
        case .entry(let e):
            out.append(FindIndex.Part("text", e.text))
            for (n, d) in e.debrief.enumerated() { out.append(FindIndex.Part("\(n)", d.question + "\n" + d.answer)) }
        }
        return out
    }

    /// One of them, without reading all of a book.
    func text(_ spot: String) -> String? {
        switch what {
        case .chat(let c): return c.messages.first { $0.id.uuidString == spot }.map(Self.words)
        case .file(let u, _) where Self.isPDF(u): return Self.page(u, spot)
        case .document(let a, _) where a.kind == .pdf: return Self.page(AttachmentStore.url(a), spot)
        default: return parts().first { $0.spot == spot }?.text
        }
    }

    /// What there is to read in it: a drawing in a reply goes by its name, its code isn't looked through.
    static func words(_ m: Message) -> String { m.role == .assistant ? InReply.plain(m.text) : m.text }

    static func isSaid(_ m: Message) -> Bool { (m.role == .user || m.role == .assistant) && !m.text.isEmpty }

    /// Its words are gone through: text and PDFs, not source code or data.
    static func reads(_ url: URL) -> Bool {
        guard FileRef.reads(url), let t = UTType(filenameExtension: url.pathExtension) else { return false }
        return !t.conforms(to: .sourceCode) && !t.conforms(to: .json)
    }

    static func isPDF(_ url: URL) -> Bool { UTType(filenameExtension: url.pathExtension)?.conforms(to: .pdf) == true }

    private static func pages(_ url: URL, isPDF: Bool) -> [FindIndex.Part] {
        guard isPDF else { return FileDesk.words(url, isPDF: false).map { FindIndex.Part("1", $0) } }
        guard let d = PDFDocument(url: url) else { return [] }
        var out: [FindIndex.Part] = []
        for i in 0..<min(d.pageCount, 2000) {
            if Task.isCancelled { return out }
            autoreleasepool { if let t = d.page(at: i)?.string, !t.isEmpty { out.append(FindIndex.Part("\(i + 1)", t)) } }
        }
        return out
    }

    private static func page(_ url: URL, _ spot: String) -> String? {
        guard let n = Int(spot), let d = PDFDocument(url: url) else { return nil }
        return d.page(at: n - 1)?.string
    }
}
