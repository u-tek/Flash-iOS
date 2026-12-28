/*
 * FindLook.swift — one search through everything: first what has the very words, then what the
 * index finds by words and by meaning (FindIndex). Each thing found says where it opens: at the
 * message, the page, the second.
 */

import Foundation
import HubKit

/// A thing that was found.
struct FoundThing: Identifiable, Sendable {
    enum Opens: Sendable {
        /// `words`: what to go to in it; nil: the chat's name was found
        case chat(UUID, message: UUID?, words: String)
        /// `chat`: the one it was sent in
        case file(FileRef, FileReading.Place?, reads: Bool, chat: UUID?)
        case recording(UUID, second: Double?)
        /// `chat`: the one it was sent or made in
        case picture(Attachment, chat: UUID)
        case photo(PhotoHit)
        case entry(UUID)
    }

    let id: String
    let group: FindGroup
    let title: String
    /// the part with the words
    var line: String?
    /// where that is: a page, a time
    var note: String?
    let symbol: String
    let opens: Opens
    /// All of the passage, for a model that looks something up.
    var passage = ""
    var date = Date.distantPast
}

enum FindLook {
    /// `sense`: what the search means; nil: only its words count. `chats`: false where the chats with
    /// the very words are known already.
    static func look(_ q: String, _ things: [FindThing], in shelf: FindShelf = .main, sense: (kind: MeaningModel.Kind, vector: [Float])?,
                     exactChats chats: Bool = true, most: Int = 40) async -> [FoundThing] {
        var out: [FoundThing] = [], had = Set<String>(), count: [FindGroup: Int] = [:], vague: [FindGroup: Int] = [:]
        func add(_ f: FoundThing) {
            guard count[f.group, default: 0] < most, had.insert(f.id).inserted else { return }
            count[f.group, default: 0] += 1
            out.append(f)
        }
        let kept = await shelf.known() ?? [:]
        for t in things {
            if Task.isCancelled { return [] }
            var isListed = false
            if case .chat = t.what { isListed = !chats }
            if let f = (isListed ? nil : exact(q, t)) ?? fresh(q, t, kept[t.id]) { add(f) }
        }
        let known = Dictionary(things.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let hits = await shelf.search(q, sense, limit: 200, among: Set(known.keys))
        for h in hits where !had.contains(h.id) {
            if Task.isCancelled { return [] }
            // a file is read again for its words, and not everybody's phone is quick at that
            guard let t = known[h.id], count[t.group, default: 0] < (t.group == .files ? min(most, 12) : most) else { continue }
            // only about the same: the nearest few are enough
            if !h.hasWords, vague[t.group, default: 0] >= 6 { continue }
            guard let f = shown(q, t, h.row) else { continue }
            if !h.hasWords { vague[t.group, default: 0] += 1 }
            add(f)
        }
        return out
    }

    // MARK: the very words

    private static func exact(_ q: String, _ t: FindThing) -> FoundThing? {
        func has(_ s: String) -> Bool { s.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        switch t.what {
        case .chat(let c):
            if let m = c.messages.last(where: { FindThing.isSaid($0) && has($0.text) && has(FindThing.words($0)) }) { return found(q, t, m.id.uuidString, around(q, FindThing.words(m))) }
            return has(c.title) ? found(q, t, nil, "") : nil
        case .file, .document:
            return has(t.name) || Finding.has(q, in: t.name) ? found(q, t, nil, "") : nil
        case .recording(let r):
            if let l = r.lines.first(where: { has($0.text) }) { return found(q, t, "\(l.start)", l.text) }
            if let n = r.notes, has(n) { return found(q, t, "notes", around(q, n)) }
            return has(r.title) || Finding.has(q, in: r.title) ? found(q, t, nil, "") : nil
        case .picture(_, let words, _):
            return !words.isEmpty && (has(words) || Finding.has(q, in: words)) ? found(q, t, "words", words) : nil
        case .entry(let e):
            if let p = t.parts().first(where: { has($0.text) }) { return found(q, t, p.spot, around(q, p.text)) }
            guard Finding.has(q, in: e.text), let s = Finding.sentence(of: e.text, for: q) else { return nil }
            return found(q, t, "text", String(e.text[s]))
        }
    }

    /// Said since the index was brought up to date: a chat or a recording with every word that tells something.
    private static func fresh(_ q: String, _ t: FindThing, _ kept: FindShelf.Known?) -> FoundThing? {
        if let k = kept, k.passages > 0, t.date.timeIntervalSince(k.date) < 1 { return nil }
        switch t.what {
        case .chat, .recording:
            let parts = t.parts()
            return Finding.first(parts.map(\.text), with: q).flatMap { found(q, t, parts[$0.index].spot, $0.passage) }
        default: return nil
        }
    }

    /// The passage the words are in.
    private static func around(_ q: String, _ text: String) -> String {
        for p in Finding.passages(text) {
            if let s = Finding.text(p, of: text), s.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil { return s }
        }
        // they go over from one to the next
        guard let r = text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) else { return "" }
        let from = text.index(r.lowerBound, offsetBy: -200, limitedBy: text.startIndex) ?? text.startIndex
        let to = text.index(r.upperBound, offsetBy: 300, limitedBy: text.endIndex) ?? text.endIndex
        return String(text[from..<to])
    }

    // MARK: what the index found

    /// nil: it says something else by now, and will be read again.
    private static func shown(_ q: String, _ t: FindThing, _ row: FindIndex.Row) -> FoundThing? {
        guard let all = t.text(row.spot), let p = Finding.text(row.place, of: all), Finding.mark(p) == row.mark else { return nil }
        return found(q, t, row.spot, p)
    }

    /// `spot`: nil when only its name has the words.
    private static func found(_ q: String, _ t: FindThing, _ spot: String?, _ passage: String) -> FoundThing {
        let line: String? = passage.isEmpty ? nil : Finding.snippet(passage, q)
        // as it stands there: the page is searched for it
        let range = Finding.sentence(of: passage, for: q) ?? JournalText.sentences(passage).first
        let sentence = range.map { String(passage[$0]).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        var f: FoundThing
        switch t.what {
        case .chat(let c):
            f = FoundThing(id: t.id, group: .chats, title: c.shownTitle, line: line, symbol: Inbox.symbol(for: c.title),
                           opens: .chat(c.id, message: spot.flatMap { UUID(uuidString: $0) }, words: sentence))
        case .file(let u, _):
            f = file(t, FileRef(u), FileThing.symbol(u), FileRef.reads(u), nil, spot, line, sentence, isPDF: FindThing.isPDF(u))
        case .document(let a, let chat):
            f = file(t, FileRef(a), a.kind == .pdf ? "doc.richtext" : "doc.text", true, chat, spot, line, sentence, isPDF: a.kind == .pdf)
        case .recording(let r):
            let at = spot.flatMap { second(q, r, from: $0, passage) }
            f = FoundThing(id: t.id, group: .recordings, title: r.title, line: line, note: at.map { RecordingReading.clock($0) } ?? Inbox.when(r.date),
                           symbol: r.talk == nil ? "waveform" : "person.2.wave.2",
                           opens: .recording(r.id, second: at))
        case .picture(let a, let words, let chat):
            f = FoundThing(id: t.id, group: .pictures, title: words.isEmpty ? (line ?? "Picture") : words, symbol: "photo", opens: .picture(a, chat: chat))
        case .entry(let e):
            f = FoundThing(id: t.id, group: .journal, title: e.at.journalDay, line: line, symbol: "book.closed", opens: .entry(e.id))
        }
        f.passage = Finding.plain(passage)
        f.date = t.date
        return f
    }

    private static func file(_ t: FindThing, _ ref: FileRef, _ symbol: String, _ reads: Bool, _ chat: UUID?, _ spot: String?, _ line: String?, _ sentence: String, isPDF: Bool) -> FoundThing {
        let place = spot.flatMap { Int($0) }.map { FileReading.Place(page: $0, sentence: sentence.isEmpty ? nil : sentence) }
        return FoundThing(id: t.id, group: .files, title: t.name, line: line, note: isPDF ? place.map { "Page \($0.page)" } : nil, symbol: symbol,
                          opens: .file(ref, place, reads: reads, chat: chat))
    }

    /// The line of a recording that has the words, from where the passage begins.
    private static func second(_ q: String, _ r: Recording, from spot: String, _ passage: String) -> Double? {
        guard let s = Double(spot) else { return nil }
        var said: [RecordingReading.Line] = [], left = passage.count
        for l in r.lines where l.start >= s && left > 0 { said.append(l); left -= l.text.count + 1 }
        return Finding.best(said.map(\.text), for: q).map { said[$0].start } ?? s
    }
}
