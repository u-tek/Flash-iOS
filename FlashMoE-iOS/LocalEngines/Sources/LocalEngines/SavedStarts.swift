/*
 * SavedStarts.swift — what a model has read of the part every chat starts with (the
 * instructions and the tools), kept as files, so the first message after opening the app or
 * a model doesn't wait for it to be read again. For GGUF and MLX models.
 *
 * They live in Caches, two per model: iOS may delete them, and they're then made again.
 */

import Foundation
#if os(iOS)
import os
#endif

/// Where in a prompt a copy of a model's state is kept.
enum ReadPlace {
    /// The end of what every chat starts with, of the user's last message, of the last tool result.
    case start, message, tool

    /// Whether a copy from this place is still of use once there's one from `new`.
    func stays(after new: ReadPlace) -> Bool {
        switch new {
        case .start: false
        case .message: self == .start
        case .tool: self != .tool
        }
    }
}

/// Bytes the app may still take.
func memoryLeft() -> Int {
    #if os(iOS)
    return os_proc_available_memory()
    #else
    return .max
    #endif
}

struct SavedStarts {
    typealias Start = (tokens: [Int32], file: URL)
    /// Shorter ones are read again quickly enough.
    static let shortest = 200
    private static let largest = 300 << 20, inAll = 1000 << 20, perModel = 2

    private let folder: URL
    private let model: String
    private let ending: String
    private(set) var all: [Start] = []

    /// `file`: one of the model's files; what was kept before it changed doesn't count.
    /// `engine`: and its version, as the files are its own. `ending`: theirs.
    init?(file: String, engine: String, ending: String) {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
              let a = try? FileManager.default.attributesOfItem(atPath: file),
              let size = (a[.size] as? NSNumber)?.int64Value, let made = a[.modificationDate] as? Date else { return nil }
        folder = caches.appendingPathComponent("starts", isDirectory: true)
        // with its folder: two downloads can hold files of the same name
        model = "\(engine)-\(file.split(separator: "/").suffix(2).joined(separator: "-"))-\(size)-\(Int(made.timeIntervalSince1970))-"
        self.ending = ending
        // the tokens are written last: without them, a file isn't whole
        for f in files() where f.lastPathComponent.hasPrefix(model) && f.pathExtension == "tokens" {
            guard let d = try? Data(contentsOf: f), !d.isEmpty, d.count % 4 == 0 else { continue }
            let tokens = d.withUnsafeBytes { b in (0..<d.count / 4).map { b.loadUnaligned(fromByteOffset: $0 * 4, as: Int32.self) } }
            all.append((tokens, f.deletingPathExtension().appendingPathExtension(ending)))
        }
    }

    /// The longest one that `tokens` begins with and goes on from.
    func best(for tokens: [Int32]) -> Start? {
        all.filter { $0.tokens.count < tokens.count && tokens.starts(with: $0.tokens) }.max { $0.tokens.count < $1.tokens.count }
    }

    /// One was opened (the newest are the last to go), or couldn't be.
    mutating func opened(_ s: Start, well: Bool) {
        let tokens = s.file.deletingPathExtension().appendingPathExtension("tokens")
        if well {
            for f in [s.file, tokens] { try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: f.path) }
        } else {
            for f in [tokens, s.file] { try? FileManager.default.removeItem(at: f) }
            all.removeAll { $0.file == s.file }
        }
    }

    /// Keeps the model's state after `tokens`, which takes about `bytes` and is written by `write`.
    mutating func keep(_ tokens: [Int32], bytes: Int, write: (URL) throws -> Bool) {
        guard tokens.count >= Self.shortest, bytes > 0, bytes <= Self.largest, !all.contains(where: { $0.tokens == tokens }) else { return }
        #if os(iOS)
        let free = (try? folder.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? 0
        guard free > 3 << 30 else { return }
        #endif
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let began = Date()
        let file = folder.appendingPathComponent("\(model)\(UUID().uuidString.prefix(8)).\(ending)")
        do {
            guard try write(file) else { throw LocalEngineError("not written") }
            try tokens.withUnsafeBytes { Data($0) }.write(to: file.deletingPathExtension().appendingPathExtension("tokens"), options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: file)
            LocalEngineHooks.log("the start of the chat couldn't be kept: \(error.localizedDescription)")
            return
        }
        LocalEngineHooks.log("kept the \(tokens.count) tokens chats start with, \(bytes >> 20) MB in \(seconds(since: began)) s")
        all.append((tokens, file))
        tidy()
    }

    /// Oldest first out: past two of this model's, and past 1 GB of everyone's.
    private mutating func tidy() {
        let now = files()
        let whole = Set(now.filter { $0.pathExtension == "tokens" }.map { $0.deletingPathExtension().lastPathComponent })
        func facts(_ f: URL) -> (date: Date, size: Int) {
            let v = try? f.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return (v?.contentModificationDate ?? .distantPast, v?.fileSize ?? 0)
        }
        var mine = 0, bytes = 0
        for (f, about) in now.filter({ $0.pathExtension != "tokens" }).map({ ($0, facts($0)) }).sorted(by: { $0.1.date > $1.1.date }) {
            let name = f.deletingPathExtension().lastPathComponent
            bytes += about.size
            if name.hasPrefix(model) { mine += 1 }
            if whole.contains(name), bytes <= Self.inAll, !(name.hasPrefix(model) && mine > Self.perModel) { continue }
            opened((tokens: [], file: f), well: false)
        }
    }

    private func files() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
    }
}
