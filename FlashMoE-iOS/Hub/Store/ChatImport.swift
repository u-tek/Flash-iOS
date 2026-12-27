/*
 * ChatImport.swift — bring your history from ChatGPT and Claude: pick the export
 * (.zip as downloaded, or the conversations.json inside) and every chat appears in
 * the chat list, searchable and ready to continue with any model.
 *
 *  ChatGPT: conversations.json is a list of chats; each holds a tree of messages
 *    ("mapping") and the leaf you were last on ("current_node"): walk up from it.
 *  Claude: conversations.json is a list of chats with "chat_messages" in order.
 *
 * Zip files are read in place (only the one entry), so a multi-gigabyte export with
 * images doesn't have to fit in memory.
 */

import Foundation
import HubKit

enum ChatImport {
    struct Outcome {
        var source: String
        var skipped = 0
        /// what came in: how it's remembered, and which chat it is
        var chats: [(key: String, id: UUID)] = []
        var added: Int { chats.count }
    }

    private static let seenKey = "hub.importedChats"

    /// Imports into the store; chats imported before are skipped. Cancelled, it keeps those that are in.
    @MainActor
    static func run(_ url: URL, into store: ConversationStore, progress: ((_ done: Int, _ of: Int) -> Void)? = nil) async throws -> Outcome {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let (source, chats) = try await Task.detached(priority: .userInitiated) { () -> (String, [(String, Conversation)]) in
            let data = url.pathExtension.lowercased() == "zip" ? try Zip.entry(named: "conversations.json", in: url) : try Data(contentsOf: url)
            return try ChatImport.parse(data)
        }.value
        var seen = Set(UserDefaults.standard.stringArray(forKey: seenKey) ?? [])
        var out = Outcome(source: source)
        for (i, (key, c)) in chats.enumerated() {
            // a few at a time, so the screen keeps up
            if i % 12 == 0 {
                progress?(i, chats.count)
                await Task.yield()
                if progress != nil { try? await Task.sleep(for: .milliseconds(8)) }
                if Task.isCancelled { break }
            }
            if seen.contains(key) { out.skipped += 1; continue }
            out.chats.append((key, store.add(c)))
            seen.insert(key)
        }
        progress?(out.added + out.skipped, chats.count)
        UserDefaults.standard.set(Array(seen), forKey: seenKey)
        store.flush()
        return out
    }

    /// Takes them out again, and they can be imported another time.
    @MainActor
    static func undo(_ o: Outcome, in store: ConversationStore) {
        for c in o.chats { store.delete(c.id) }
        var seen = Set(UserDefaults.standard.stringArray(forKey: seenKey) ?? [])
        seen.subtract(o.chats.map(\.key))
        UserDefaults.standard.set(Array(seen), forKey: seenKey)
    }

    /// (source name, [(dedupe key, chat)]).
    static func parse(_ data: Data) throws -> (String, [(String, Conversation)]) {
        guard let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw ProviderError("That file isn't a ChatGPT or Claude export (expected conversations.json).")
        }
        if arr.contains(where: { $0["mapping"] != nil }) { return ("ChatGPT", arr.compactMap(chatGPT)) }
        if arr.contains(where: { $0["chat_messages"] != nil }) { return ("Claude", arr.compactMap(claude)) }
        if arr.isEmpty { return ("export", []) }
        throw ProviderError("That file isn't a ChatGPT or Claude export (expected conversations.json).")
    }

    private static func chatGPT(_ c: [String: Any]) -> (String, Conversation)? {
        guard let mapping = c["mapping"] as? [String: Any] else { return nil }
        var node = c["current_node"] as? String
        if node == nil {
            // no current node: start from a leaf
            node = mapping.first(where: { entry in
                ((entry.value as? [String: Any])?["children"] as? [Any])?.isEmpty ?? false
            })?.key
        }
        var msgs: [Message] = []
        var hops = 0
        while let id = node, let n = mapping[id] as? [String: Any], hops < 10_000 {
            hops += 1
            if let m = n["message"] as? [String: Any],
               let role = (m["author"] as? [String: Any])?["role"] as? String, role == "user" || role == "assistant",
               (m["metadata"] as? [String: Any])?["is_visually_hidden_from_conversation"] as? Bool != true {
                let content = m["content"] as? [String: Any] ?? [:]
                var text = ""
                if let parts = content["parts"] as? [Any] {
                    text = parts.map { p -> String in
                        if let s = p as? String { return s }
                        if let d = p as? [String: Any], (d["content_type"] as? String)?.contains("image") == true { return "[image]" }
                        return ""
                    }.filter { !$0.isEmpty }.joined(separator: "\n")
                } else if let t = content["text"] as? String {
                    text = t
                }
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let date = (m["create_time"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? Date()
                    msgs.append(Message(role: role == "user" ? .user : .assistant, parts: [.text(text)], createdAt: date))
                }
            }
            node = n["parent"] as? String
        }
        guard !msgs.isEmpty else { return nil }
        msgs.reverse()
        var conv = Conversation(title: (c["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "ChatGPT chat")
        conv.messages = msgs
        conv.createdAt = (c["create_time"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? msgs[0].createdAt
        conv.updatedAt = (c["update_time"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? msgs[msgs.count - 1].createdAt
        let key = "chatgpt:" + ((c["conversation_id"] as? String) ?? (c["id"] as? String) ?? "\(conv.createdAt.timeIntervalSince1970)")
        return (key, conv)
    }

    private static func claude(_ c: [String: Any]) -> (String, Conversation)? {
        guard let items = c["chat_messages"] as? [[String: Any]] else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let iso2 = ISO8601DateFormatter()
        func date(_ v: Any?) -> Date? { (v as? String).flatMap { iso.date(from: $0) ?? iso2.date(from: $0) } }
        var msgs: [Message] = []
        for m in items {
            let sender = m["sender"] as? String ?? ""
            guard sender == "human" || sender == "assistant" else { continue }
            var text = m["text"] as? String ?? ""
            if text.isEmpty, let content = m["content"] as? [[String: Any]] {
                text = content.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
            }
            if let files = m["attachments"] as? [[String: Any]], !files.isEmpty {
                let names = files.compactMap { $0["file_name"] as? String }
                if !names.isEmpty { text += "\n\n[attached: \(names.joined(separator: ", "))]" }
            }
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            msgs.append(Message(role: sender == "human" ? .user : .assistant, parts: [.text(text)], createdAt: date(m["created_at"]) ?? Date()))
        }
        guard !msgs.isEmpty else { return nil }
        var conv = Conversation(title: (c["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Claude chat")
        conv.messages = msgs
        conv.createdAt = date(c["created_at"]) ?? msgs[0].createdAt
        conv.updatedAt = date(c["updated_at"]) ?? msgs[msgs.count - 1].createdAt
        let key = "claude:" + ((c["uuid"] as? String) ?? "\(conv.createdAt.timeIntervalSince1970)")
        return (key, conv)
    }
}

/// Just enough of the ZIP format to pull one file out (stored or deflated, ZIP64 aware).
enum Zip {
    static func entry(named name: String, in url: URL) throws -> Data {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        let size = try fh.seekToEnd()
        func read(_ at: UInt64, _ n: Int) throws -> Data {
            try fh.seek(toOffset: at)
            let d = try fh.read(upToCount: n) ?? Data()
            guard d.count == n else { throw ProviderError("The zip file looks damaged.") }
            return d
        }
        func u16(_ d: Data, _ o: Int) -> UInt64 { UInt64(d[d.startIndex + o]) | UInt64(d[d.startIndex + o + 1]) << 8 }
        func u32(_ d: Data, _ o: Int) -> UInt64 { u16(d, o) | u16(d, o + 2) << 16 }
        func u64(_ d: Data, _ o: Int) -> UInt64 { u32(d, o) | u32(d, o + 4) << 32 }

        // end of central directory: in the last 64 KB
        let tailLen = Int(min(size, 65_557))
        let tail = try read(size - UInt64(tailLen), tailLen)
        let bytes = [UInt8](tail)
        guard let eocd = stride(from: bytes.count - 22, through: 0, by: -1).first(where: {
            bytes[$0] == 0x50 && bytes[$0 + 1] == 0x4b && bytes[$0 + 2] == 0x05 && bytes[$0 + 3] == 0x06
        }) else { throw ProviderError("That isn't a zip file.") }
        var count = u16(tail, eocd + 10)
        var cdSize = u32(tail, eocd + 12)
        var cdOffset = u32(tail, eocd + 16)
        if cdOffset == 0xffff_ffff || count == 0xffff, eocd >= 20,
           u32(tail, eocd - 20) == 0x0706_4b50 {                       // ZIP64 locator
            let z64 = try read(u64(tail, eocd - 20 + 8), 56)
            if u32(z64, 0) == 0x0606_4b50 {
                count = u64(z64, 32); cdSize = u64(z64, 40); cdOffset = u64(z64, 48)
            }
        }
        guard cdOffset + cdSize <= size, cdSize < 512 * 1024 * 1024 else { throw ProviderError("The zip file looks damaged.") }
        let cd = try read(cdOffset, Int(cdSize))
        var p = 0
        for _ in 0..<count {
            guard p + 46 <= cd.count, u32(cd, p) == 0x0201_4b50 else { break }
            let method = u16(cd, p + 10)
            var comp = u32(cd, p + 20), plain = u32(cd, p + 24)
            let nameLen = Int(u16(cd, p + 28)), extraLen = Int(u16(cd, p + 30)), commentLen = Int(u16(cd, p + 32))
            var local = u32(cd, p + 42)
            guard p + 46 + nameLen + extraLen <= cd.count else { break }
            let entryName = String(decoding: cd[(cd.startIndex + p + 46)..<(cd.startIndex + p + 46 + nameLen)], as: UTF8.self)
            if entryName == name || entryName.hasSuffix("/" + name) {
                // ZIP64 extra field: the 0xffffffff values, in order
                var e = p + 46 + nameLen
                let end = e + extraLen
                while e + 4 <= end {
                    let id = u16(cd, e), len = Int(u16(cd, e + 2))
                    if id == 1 {
                        var q = e + 4
                        if plain == 0xffff_ffff { plain = u64(cd, q); q += 8 }
                        if comp == 0xffff_ffff { comp = u64(cd, q); q += 8 }
                        if local == 0xffff_ffff { local = u64(cd, q) }
                    }
                    e += 4 + len
                }
                guard comp < 2 * 1024 * 1024 * 1024, plain < 2 * 1024 * 1024 * 1024 else {
                    throw ProviderError("\(name) is too large to import.")
                }
                let lh = try read(local, 30)
                guard u32(lh, 0) == 0x0403_4b50 else { throw ProviderError("The zip file looks damaged.") }
                let start = local + 30 + u16(lh, 26) + u16(lh, 28)
                let raw = try read(start, Int(comp))
                switch method {
                case 0: return raw
                case 8:
                    // raw DEFLATE (what Apple calls zlib)
                    return try (raw as NSData).decompressed(using: .zlib) as Data
                default:
                    throw ProviderError("The zip uses a compression the app can't read. Unzip it in the Files app and pick \(name).")
                }
            }
            p += 46 + nameLen + extraLen + commentLen
        }
        throw ProviderError("No \(name) in that zip. Pick the export zip from ChatGPT or Claude.")
    }
}
